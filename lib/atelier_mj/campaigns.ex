defmodule AtelierMj.Campaigns do
  @moduledoc """
  Campagnes (ensembles de donjons) et import de livres PDF.

  L'import se fait en deux temps, chacun dans une tâche de fond dont
  l'avancement est diffusé (PubSub `pdf_import:<id>`) :

  1. **analyse** : extraction du texte et des images, repérage des donjons,
     créatures, PNJ et objets (`Analyzer`) ;
  2. **génération**, pour les donjons choisis par l'utilisateur : campagne,
     donjons et niveaux, plans, fiches (blocs du livre, sinon AideDD), jetons
     et objets. Les créatures introuvables sont signalées.
  """
  import Ecto.Query
  require Logger

  alias AtelierMj.{Cards, Dungeons, Maps, Repo, Storage, Tokens}
  alias AtelierMj.Cards.{AideDD, Parser}
  alias AtelierMj.Campaigns.{Analyzer, Campaign, Corrections, Ocr, OcrCache}
  alias AtelierMj.Campaigns.{PdfExtractor, PdfImport}
  alias AtelierMj.Dungeons.Dungeon

  # --- Campagnes ----------------------------------------------------------------------

  def list_campaigns(user) do
    Repo.all(
      from c in Campaign,
        where: c.user_id == ^user.id,
        order_by: [desc: c.updated_at, desc: c.id],
        preload: [:dungeons]
    )
  end

  def get_campaign(user, id) do
    case Repo.get_by(Campaign, id: id, user_id: user.id) do
      nil ->
        nil

      c ->
        Repo.preload(c,
          dungeons:
            from(d in Dungeon,
              order_by: [asc_nulls_last: d.book_page, asc: d.id],
              preload: :levels
            )
        )
    end
  end

  def change_campaign(c, attrs \\ %{}), do: Campaign.changeset(c, attrs)

  def create_campaign(user, attrs),
    do: %Campaign{user_id: user.id} |> Campaign.changeset(attrs) |> Repo.insert()

  def update_campaign(c, attrs), do: c |> Campaign.changeset(attrs) |> Repo.update()

  @doc "Supprime la campagne et ses donjons (les fiches et cartes restent dans les bibliothèques)."
  def delete_campaign(user, %Campaign{} = c) do
    c = Repo.preload(c, :dungeons)
    for d <- c.dungeons, do: Dungeons.delete_dungeon(user, d)
    Repo.delete(c)
  end

  def campaign_cards(user, %Campaign{card_ids: ids}), do: Cards.get_cards(user, ids)

  @doc "Cartes d'ensemble de la campagne (maps sans grille), dans l'ordre du livre."
  def campaign_overview_maps(user, %Campaign{overview_map_ids: ids}) do
    ids = ids || []

    maps =
      from(m in Maps.DungeonMap, where: m.user_id == ^user.id and m.id in ^ids)
      |> Repo.all()
      |> Map.new(&{&1.id, &1})

    for id <- ids, m = maps[id], do: m
  end

  # --- Imports ---------------------------------------------------------------------------

  def list_imports(user) do
    Repo.all(from i in PdfImport, where: i.user_id == ^user.id, order_by: [desc: i.id])
  end

  def get_import(user, id), do: Repo.get_by(PdfImport, id: id, user_id: user.id)

  def topic(%PdfImport{id: id}), do: "pdf_import:#{id}"

  @doc "Enregistre le PDF envoyé et lance son analyse."
  def create_import(user, tmp_path, filename) do
    with {:ok, dir} <- Storage.store_pdf(tmp_path, user.id),
         {:ok, import} <-
           %PdfImport{user_id: user.id}
           |> PdfImport.changeset(%{
             filename: String.slice(filename, 0, 200),
             dir: dir,
             status: "pending"
           })
           |> Repo.insert() do
      Logger.info("Import PDF reçu : #{filename}", event: :pdf_import_created)
      run(fn -> analyze(import) end)
      {:ok, import}
    end
  end

  def delete_import(%PdfImport{} = import) do
    Storage.delete_dir(import.dir)
    Repo.delete(import)
  end

  @page_dpi 100

  @doc """
  Page `n` du PDF importé en PNG (#{@page_dpi} dpi), rendue une fois puis gardée
  avec l'import. Renvoie son chemin relatif au stockage.
  """
  def page_image(%PdfImport{dir: dir} = import, n) when is_integer(n) and n > 0 do
    rel = Path.join([dir, "pages", "p#{n}.png"])

    with {:ok, abs} <- Storage.absolute_path(rel) do
      if File.regular?(abs) do
        {:ok, rel}
      else
        File.mkdir_p!(Path.dirname(abs))
        base = Path.rootname(abs)
        args = ~w(-r #{@page_dpi} -png -f #{n} -l #{n} -singlefile) ++ [pdf_path(import), base]

        case System.cmd("pdftoppm", args, stderr_to_stdout: true) do
          {_, 0} -> if File.regular?(abs), do: {:ok, rel}, else: {:error, :no_page}
          _ -> {:error, :render}
        end
      end
    end
  end

  def page_image(_import, _n), do: {:error, :invalid}

  @doc "Résolution des pages rendues par `page_image/2`."
  def page_dpi, do: @page_dpi

  @doc "Chemin absolu d'une image extraite (`img-PPP-NNN`) d'un import."
  def image_path(%PdfImport{dir: dir}, key) do
    if key =~ ~r/^img-\d+-\d+$/ do
      Storage.absolute_path(Path.join(dir, key <> ".png"))
    else
      {:error, :invalid}
    end
  end

  defp import_cover(user, %PdfImport{dir: dir}) do
    case Storage.copy(Path.join(dir, "cover.png"), user.id, :covers) do
      {:ok, rel} -> rel
      _ -> nil
    end
  end

  defp pdf_path(%PdfImport{dir: dir}) do
    {:ok, path} = Storage.absolute_path(Path.join(dir, "source.pdf"))
    path
  end

  defp run(fun) do
    if Application.get_env(:atelier_mj, :sync_jobs),
      do: fun.(),
      else: Task.Supervisor.start_child(AtelierMj.TaskSupervisor, fun)
  end

  defp progress(import, attrs) do
    {:ok, import} = import |> PdfImport.changeset(attrs) |> Repo.update()
    Phoenix.PubSub.broadcast(AtelierMj.PubSub, topic(import), {:pdf_import, import})
    import
  end

  # --- 1. Analyse ----------------------------------------------------------------------------

  def analyze(%PdfImport{} = import) do
    pdf = pdf_path(import)
    {:ok, dir} = Storage.absolute_path(import.dir)

    try do
      import = progress(import, %{status: "analyzing", progress: 5, message: "Lecture du PDF…"})

      with true <- PdfExtractor.available?() || {:error, :poppler_missing},
           {:ok, pages} <- PdfExtractor.page_count(pdf),
           {:ok, lines, images, mode, offset, origin} <- extract(import, pdf, pages, dir),
           span = analysis_spans(origin),
           _ =
             progress(import, %{
               progress: span.markers,
               message: "Lecture des numéros sur les plans…"
             }),
           images = with_markers(images),
           _ =
             progress(import, %{
               progress: span.captions,
               message: "Lecture des légendes des portraits…"
             }),
           images = with_captions(images),
           # Couverture (page 1) : image de la boîte quand la campagne est commandée.
           _ = PdfExtractor.render_cover(pdf, Path.join(dir, "cover.png")),
           import =
             progress(import, %{
               progress: span.analysis,
               message: "Analyse des donjons et des fiches…"
             }) do
        analysis =
          lines
          |> Analyzer.analyze(images,
            outline: PdfExtractor.outline(pdf),
            creature_names: aidedd_monster_names(),
            item_names: aidedd_item_names(),
            page_offset: offset,
            on_step: fn f, message ->
              progress(import, %{
                progress: span.analysis + round(min(f, 1) * (99 - span.analysis)),
                message: message
              })
            end
          )
          |> Map.put("pages", pages)
          |> Map.put("mode", mode)
          |> Map.put("page_offset", offset)

        progress(import, %{
          status: "ready",
          progress: 100,
          message: "#{length(analysis["dungeons"])} donjon(s) identifié(s).",
          analysis: analysis
        })

        Logger.info("Import PDF analysé : #{import.filename}", event: :pdf_import_analyzed)
      else
        {:error, reason} -> fail(import, reason)
      end
    rescue
      e ->
        Logger.error("Analyse PDF en échec : #{Exception.message(e)}", event: :pdf_import_failed)
        fail(import, :crash)
    end
  end

  # Texte du PDF s'il est exploitable, sinon reconnaissance (OCR) page par page.
  defp extract(import, pdf, pages, dir) do
    if PdfExtractor.text_layer_usable?(pdf, pages) do
      progress(import, %{progress: 5, message: "Extraction du texte (#{pages} pages)…"})

      with {:ok, lines} <- PdfExtractor.lines(pdf),
           _ = progress(import, %{progress: 12, message: "Extraction des images…"}),
           {:ok, images} <- PdfExtractor.images(pdf, dir) do
        {:ok, lines, images, "text", Ocr.page_offset(lines), :text}
      end
    else
      if Ocr.available?() do
        Logger.info("Import PDF : texte inexploitable, lecture par OCR (#{pages} pages)",
          event: :pdf_import_ocr
        )

        case OcrCache.fetch(pdf, dir) do
          {:ok, lines, images, offset} ->
            progress(import, %{progress: 1, message: "OCR du livre déjà lu : réutilisé."})
            {:ok, lines, images, "ocr", offset, :ocr_cache}

          :miss ->
            progress(import, %{
              progress: 5,
              message: "Texte du PDF inexploitable : lecture des pages (OCR)…"
            })

            {:ok, lines, images, offset} = read_pages(import, pdf, pages, dir)
            OcrCache.store(pdf, lines, images, offset)
            {:ok, lines, images, "ocr", offset, :ocr}
        end
      else
        {:error, :ocr_missing}
      end
    end
  end

  # Début (en %) des étapes qui suivent la lecture du livre, d'après leur durée
  # mesurée dans l'app sur un livre de 474 pages : numéros des plans (~40 s),
  # légendes des portraits (~70 s), analyse (~2 min 15). L'OCR, quand il faut
  # le faire, dure bien plus que tout le reste (5 → 85 %).
  defp analysis_spans(:ocr), do: %{markers: 85, captions: 87, analysis: 91}
  defp analysis_spans(:ocr_cache), do: %{markers: 1, captions: 18, analysis: 46}
  defp analysis_spans(:text), do: %{markers: 20, captions: 33, analysis: 55}

  defp read_pages(import, pdf, pages, dir) do
    Ocr.run(pdf, 1..pages, dir, fn done, total ->
      if rem(done, 5) == 0 or done == total do
        progress(import, %{
          progress: 5 + round(done / total * 80),
          message: "Lecture des pages (OCR) : #{done}/#{total}…"
        })
      end
    end)
  end

  defp fail(import, reason) do
    message =
      case reason do
        :poppler_missing ->
          "Outils PDF (Poppler) absents du serveur."

        :ocr_missing ->
          "Ce PDF n'a pas de texte exploitable et l'OCR (Tesseract, français) n'est pas installé."

        :not_a_pdf ->
          "Ce fichier n'est pas un PDF lisible."

        _ ->
          "L'analyse du PDF a échoué."
      end

    Logger.warning("Import PDF en échec : #{inspect(reason)}", event: :pdf_import_failed)
    progress(import, %{status: "failed", message: message})
  end

  # --- 2. Génération ---------------------------------------------------------------------------

  @doc """
  Génère la campagne pour les donjons choisis.
  `opts` : `%{"name" => …, "dungeons" => [ids], "loose" => true|false}`.
  """
  def generate(user, %PdfImport{status: "ready"} = import, opts) do
    import =
      progress(import, %{
        status: "generating",
        progress: 0,
        message: "Création de la campagne…",
        warnings: []
      })

    run(fn -> do_generate(user, import, opts) end)
    {:ok, import}
  end

  def generate(_user, _import, _opts), do: {:error, :not_ready}

  defp do_generate(user, import, opts) do
    # Les plans déjà réglés gardent leurs réglages, pour ceux qui vont être créés.
    Maps.Memory.save_all(user)

    a = import.analysis
    selected = MapSet.new(opts["dungeons"] || [])
    dungeons = Enum.filter(a["dungeons"], &(&1["id"] in selected))
    statblocks = Map.new(a["statblocks"], &{&1["id"], &1})
    items = Map.new(a["items"], &{&1["id"], &1})
    name = (opts["name"] || a["title"] || import.filename) |> to_string() |> String.slice(0, 160)

    {:ok, campaign} =
      create_campaign(user, %{
        name: name,
        notes: "Importée depuis « #{import.filename} ».",
        cover_path: import_cover(user, import)
      })

    state = %{
      user: user,
      import: import,
      cache: %{},
      warnings: [],
      statblocks: statblocks,
      tables: a["tables"] || [],
      portraits: a["portraits"] || %{},
      # Plans déjà créés, par image du livre : une carte d'ensemble qui sert aussi
      # de plan à un niveau (Thyléa, les îles) n'est pas dupliquée.
      map_keys: %{},
      # Usage privé : illustrations des fiches AideDD (case cochée à l'import).
      aidedd_images: opts["aidedd_images"] in [true, "true"]
    }

    total = max(length(dungeons), 1)

    state =
      dungeons
      |> Enum.with_index()
      |> Enum.reduce(state, fn {d, i}, st ->
        progress(import, %{progress: round(i / total * 78), message: "Donjon « #{d["name"]} »…"})
        generate_dungeon(st, campaign, d, items)
      end)

    # Fiches hors donjon (PNJ du village, objets…), si demandé.
    {state, loose_ids} =
      if opts["loose"] in [true, "true"] do
        progress(import, %{progress: 79, message: "Fiches hors donjon…"})
        sb = for id <- a["loose"]["statblocks"], sbx = statblocks[id], do: {:sb, sbx}
        it = for id <- a["loose"]["items"], itx = items[id], do: {:item, itx}

        Enum.reduce(sb ++ it, {state, []}, fn entry, {st, ids} ->
          {st, card} =
            case entry do
              {:sb, s} -> card_from_statblock(st, s)
              {:item, it} -> book_item_card(st, it)
            end

          ids = if(card, do: ids ++ [card.id], else: ids)

          # Tables de l'objet (roue de la fortune) : à côté de sa carte.
          tables =
            case entry do
              {:item, it} -> it["tables"] || []
              _ -> []
            end

          Enum.reduce(tables, {st, ids}, fn id, {st, ids} ->
            {st, table} = table_card(st, id)
            {st, if(table && card, do: ids ++ [table.id], else: ids)}
          end)
        end)
      else
        {state, []}
      end

    # Cartes d'ensemble (continent, îles, cité) : maps sans grille de la campagne.
    # Celle qui sert de plan à un niveau est ce plan (son mode interactif a les
    # points d'intérêt) ; chacune des autres devient un donjon d'un niveau, pour y
    # jouer aussi (jetons sur la carte).
    {state, overviews} =
      Enum.reduce(a["overviews"] || [], {state, []}, fn ov, {st, acc} ->
        name = ov["name"] || "Carte d'ensemble (p. #{book_page(st, ov)})"

        case st.map_keys[ov["image"]] && Maps.get_map(st.user, st.map_keys[ov["image"]]) do
          %{} = map ->
            {:ok, map} = Maps.set_gridless(map, true)
            {st, acc ++ [{map, name, :level, ov["page"]}]}

          nil ->
            with {:ok, path} <- image_path(st.import, ov["image"]),
                 {:ok, map} <-
                   Maps.create_map_from_upload(
                     st.user,
                     path,
                     "#{String.slice(name, 0, 120)}.png"
                   ),
                 {:ok, map} <- Maps.set_gridless(map, true) do
              {st, acc ++ [{map, name, :alone, ov["page"]}]}
            else
              _ -> {st, acc}
            end
        end
      end)

    overview_ids = Enum.map(overviews, fn {map, _, _, _} -> map.id end)

    overview_dungeons(
      user,
      campaign,
      for({map, name, :alone, page} <- overviews, do: {map, name, page})
    )

    {:ok, _} = update_campaign(campaign, %{card_ids: loose_ids, overview_map_ids: overview_ids})

    progress(import, %{progress: 81, message: "Calibrage des plans…"})
    calibrate_maps(user, Map.values(state.map_keys) ++ overview_ids)

    # Ce que le scan ne laisse pas lire, corrigé une fois pour toutes.
    progress(import, %{progress: 83, message: "Corrections du livre…"})

    unfixed =
      Corrections.apply_to(user, campaign, Corrections.dir(user, pdf_path(import)))

    warnings = (Enum.reverse(state.warnings) |> Enum.uniq()) ++ unfixed

    progress(import, %{
      status: "generated",
      progress: 100,
      campaign_id: campaign.id,
      warnings: warnings,
      message: "Campagne créée : #{length(dungeons)} donjon(s)."
    })

    Logger.info(
      "Campagne générée « #{name} » (#{length(dungeons)} donjon(s), #{length(warnings)} avertissement(s))",
      event: :campaign_generated
    )
  rescue
    e ->
      Logger.error("Génération en échec : #{Exception.message(e)}",
        event: :campaign_generation_failed
      )

      progress(import, %{
        status: "ready",
        message: "La génération a échoué : #{Exception.message(e)}"
      })
  end

  defp generate_dungeon(st, campaign, d, items) do
    levels = d["levels"]

    {:ok, dungeon} =
      Dungeons.create_dungeon(st.user, %{
        "name" => d["name"],
        "levels" => max(length(levels), 1),
        "notes" => "Pages #{Enum.join(d["pages"], "–")} du livre."
      })

    {:ok, dungeon} =
      Dungeons.update_dungeon(dungeon, %{
        campaign_id: campaign.id,
        book_page: List.first(d["pages"] || [])
      })

    st =
      dungeon.levels
      |> Enum.zip(levels)
      |> Enum.reduce(st, fn {level, info}, st ->
        {:ok, level} = Dungeons.rename_level(level, String.slice(info["name"], 0, 120))
        st = put_map(st, level, info, d)

        # Une carte de point d'intérêt par lieu numéroté du plan (marqueur 1 → « O1. … »).
        for ev <- info["events"] || [] do
          Dungeons.add_event(dungeon, %{
            "title" => String.slice("#{ev["code"]}. #{ev["name"]}", 0, 120),
            "trigger" =>
              String.slice("Marqueur #{ev["marker"]} du plan « #{info["name"]} »", 0, 200),
            "text" => ev["text"],
            "level_id" => level.id
          })
          |> place_imported_event(ev)
        end

        st =
          Enum.reduce(info["creatures"], st, fn creature, st ->
            add_creature(st, Dungeons.get_level(st.user, dungeon.id, level.id), creature, d, info)
          end)

        # Objets cités dans les lieux du niveau (annexe du livre ou AideDD).
        Enum.reduce(info["items"] || [], st, fn entry, st ->
          {st, card} =
            if entry["item"],
              do: book_item_card(st, items[entry["item"]]),
              else: aidedd_item_card(st, entry["aidedd"])

          if card do
            Dungeons.add_card(
              st.user,
              Dungeons.get_level(st.user, dungeon.id, level.id),
              card.id,
              :item
            )
          end

          st =
            if card,
              do:
                Map.update(
                  st,
                  :item_links,
                  [{level.id, card, entry}],
                  &[{level.id, card, entry} | &1]
                ),
              else: st

          tables = if entry["item"], do: (items[entry["item"]] || %{})["tables"], else: nil
          if card, do: add_tables(st, dungeon.id, level.id, tables, :item), else: st
        end)
      end)

    # Créatures rattachées à leurs lieux ; un lieu rangé sur un autre plan y
    # emmène ses créatures.
    st = link_creatures(st, dungeon)
    st = link_items(st, dungeon)

    # Points d'intérêt numérotés comme leurs codes (O7 avant O8, même rangé
    # sur un autre plan).
    Dungeons.renumber_events_by_code(dungeon)

    # Objets du chapitre : sur le premier niveau.
    first = Dungeons.get_level(st.user, dungeon.id, hd(dungeon.levels).id)

    placed =
      for l <- levels, it <- l["items"] || [], it["item"], into: MapSet.new(), do: it["item"]

    Enum.reduce(d["items"], st, fn id, st ->
      with false <- MapSet.member?(placed, id),
           %{} = item <- items[id],
           {st, %{} = card} <- book_item_card(st, item) do
        Dungeons.add_card(
          st.user,
          Dungeons.get_level(st.user, dungeon.id, first.id),
          card.id,
          :item
        )

        add_tables(st, dungeon.id, first.id, item["tables"], :item)
      else
        {st, _} -> st
        _ -> st
      end
    end)
  end

  # Une carte d'ensemble qui n'est le plan d'aucun niveau devient un donjon à elle
  # seule (un niveau, cette carte) : on ne parle que de donjons, et le mode
  # interactif est le même partout.
  defp overview_dungeons(user, campaign, maps) do
    # Donjon du même nom (« Île de Yonder » : sa forteresse) : la carte de l'île
    # devient son premier niveau, « Vue d'ensemble », plutôt qu'un second donjon.
    existing =
      for d <- Dungeons.list_dungeons(user),
          d.campaign_id == campaign.id,
          into: %{},
          do: {Analyzer.normalize_name(d.name), d}

    for {map, name, page} <- maps do
      name = String.slice(name, 0, 120)

      case existing[Analyzer.normalize_name(name)] do
        %Dungeon{} = dungeon -> overview_level(user, dungeon, map)
        nil -> overview_dungeon(user, campaign, map, name, page)
      end
    end
  end

  defp overview_level(user, dungeon, map) do
    {:ok, level} = Dungeons.add_level(user, dungeon)
    {:ok, level} = Dungeons.rename_level(level, "Vue d'ensemble")
    Dungeons.set_map(user, level, map.id)

    Enum.reduce(2..level.position//1, Dungeons.get_level(user, dungeon.id, level.id), fn _, l ->
      {:ok, _} = Dungeons.move_level(l, -1)
      Dungeons.get_level(user, dungeon.id, level.id)
    end)

    dungeon
  end

  defp overview_dungeon(user, campaign, map, name, page) do
    {:ok, dungeon} =
      Dungeons.create_dungeon(user, %{
        "name" => name,
        "levels" => 1,
        "notes" => "Carte d'ensemble du livre."
      })

    {:ok, dungeon} =
      Dungeons.update_dungeon(dungeon, %{campaign_id: campaign.id, book_page: page})

    {:ok, level} = Dungeons.rename_level(hd(dungeon.levels), name)
    Dungeons.set_map(user, level, map.id)
    dungeon
  end

  # Numéros lus sur les plans (les grandes images), pour rattacher les points
  # d'intérêt au bon plan et les y poser.
  defp with_markers(images) do
    images
    |> Task.async_stream(
      fn img ->
        area = (Map.get(img, :width) || 0) * (Map.get(img, :height) || 0)
        role = Map.get(img, :role) || "map"

        cond do
          not is_binary(Map.get(img, :path)) ->
            img

          role == "map" and area >= 400_000 ->
            img
            |> Map.put(:markers, AtelierMj.Markers.detect(img.path))
            |> put_title_words()

          # Plan sombre presque sans texte lisible (le Royaume Englouti) pris
          # pour une peinture : ses numéros de lieux (1, 2, 3, 4…) le trahissent.
          role == "art" and area >= 1_200_000 ->
            markers = AtelierMj.Markers.detect(img.path)

            if numbered_plan?(markers),
              do: img |> Map.put(:role, "map") |> Map.put(:markers, markers) |> put_title_words(),
              else: img

          true ->
            img
        end
      end,
      max_concurrency: System.schedulers_online(),
      timeout: 600_000,
      on_timeout: :kill_task
    )
    |> Enum.zip(images)
    |> Enum.map(fn
      {{:ok, img}, _} ->
        img

      {_, img} ->
        Logger.warning("Numéros du plan non lus (délai dépassé) : #{Map.get(img, :key)}")
        img
    end)
  end

  # Légendes manuscrites des illustrations, que l'OCR des pages lit mal.
  defp with_captions(images) do
    paths = for img <- images, Map.get(img, :role) == "art", path = Map.get(img, :path), do: path
    readings = AtelierMj.Captions.read(paths)
    Enum.map(images, &Map.put(&1, :readings, readings[Map.get(&1, :path)] || []))
  end

  # Plans importés : réglages gardés d'un import précédent (calibrage, grille
  # redressée, lignes écartées…), sinon la grille si elle ressort nettement.
  # Après les points d'intérêt : un plan redressé les fait tourner avec lui.
  defp calibrate_maps(user, ids) do
    ids
    |> Enum.uniq()
    |> Task.async_stream(
      fn id ->
        map = Maps.get_map(user, id)

        with :none <- Maps.Memory.restore(map),
             false <- map.gridless,
             {:ok, path} <- Storage.absolute_path(map.image_path),
             %{} = grid <- AtelierMj.Grid.detect(path) do
          Maps.calibrate(map, grid)
        end
      end,
      max_concurrency: System.schedulers_online(),
      timeout: 300_000,
      on_timeout: :kill_task
    )
    |> Stream.run()
  end

  defp place_imported_event({:ok, event}, %{"x" => x, "y" => y})
       when is_number(x) and is_number(y),
       do: Dungeons.place_event(event, x, y)

  defp place_imported_event(result, _ev), do: result

  # Carte d'ensemble possible : les grands mots de son titre.
  # Lieux numérotés à partir de 1 : au moins 1, 2, 3 et 4 sur l'image.
  defp numbered_plan?(markers) do
    found = MapSet.new(markers, & &1["n"])
    Enum.all?(1..4, &MapSet.member?(found, &1))
  end

  defp put_title_words(img) do
    if Map.get(img, :overview) != false,
      do: Map.put(img, :title_words, AtelierMj.MapTitle.words(img.path, img.width)),
      else: img
  end

  defp put_map(st, level, info, d) do
    with key when is_binary(key) <- info["map"],
         {:ok, path} <- image_path(st.import, key),
         {:ok, map} <-
           Maps.create_map_from_upload(
             st.user,
             path,
             "#{Dungeons.label(d["name"], info["name"])}.png"
           ) do
      Dungeons.set_map(st.user, level, map.id)
      put_in(st.map_keys[key], map.id)
    else
      nil -> st
      _ -> warn(st, "Plan illisible pour « #{Dungeons.label(d["name"], info["name"])} ».")
    end
  end

  defp add_creature(st, level, creature, d, info) do
    where = Dungeons.label(d["name"], creature["location"] || info["name"])
    sb = creature["statblock"] && st.statblocks[creature["statblock"]]

    # La fiche du livre prime (personnage ou monstre, même s'il existe sur
    # AideDD : l'empyréen du livre n'est pas celui du Manuel des monstres).
    # Sinon la version 2024 d'AideDD, sinon alerte.
    {st, card} =
      if sb != nil do
        card_from_statblock(st, sb)
      else
        case card_from_aidedd(st, creature["name"]) do
          {st, nil} -> {warn_missing(st, creature["name"], where, book_page(st, creature)), nil}
          found -> found
        end
      end

    {st, card} = named_card(st, card, creature["named"])

    if card do
      st =
        Map.update(
          st,
          :creature_links,
          [{level.id, card, creature}],
          &[{level.id, card, creature} | &1]
        )

      {:ok, level} = Dungeons.add_card(st.user, level, card.id, :npc)

      # Jeton : un par créature présente.
      with {:ok, token} <- Tokens.create_token_from_card(st.user, card) do
        sheet = Dungeons.level_sheet(st.user, level)
        current = Enum.find(sheet.items, &(&1.token_id == token.id))
        count = max(creature["count"] || 1, (current && current.quantity) || 0)
        Tokens.set_item(sheet, token.id, %{quantity: count})
      end

      # Tableaux auxquels renvoie la fiche (sorts de domaine des empyréens).
      Enum.reduce((sb && sb["tables"]) || [], st, fn id, st ->
        {st, table} = table_card(st, id)

        if table,
          do:
            Dungeons.add_card(
              st.user,
              Dungeons.get_level(st.user, level.dungeon_id, level.id),
              table.id,
              :npc
            )

        st
      end)
    else
      st
    end
  end

  # Chaque créature est rattachée aux points d'intérêt où le livre la place
  # (« O7. Grotte de l'oracle » : le tapis étrangleur). Un lieu rangé sur un
  # autre plan que la créature y emmène ses jetons.
  defp link_creatures(st, dungeon) do
    by_title = Map.new(Dungeons.list_events(dungeon), &{event_key(&1.title), &1})

    for {level_id, card, creature} <- Enum.reverse(st[:creature_links] || []),
        {label, count} <- creature_places(creature),
        event = by_title[event_key(label)] do
      {event, card, level_id, count}
    end
    |> Enum.group_by(fn {event, card, _, _} -> {event.id, card.id} end)
    |> Enum.each(fn {_, [{event, card, _, _} | _] = group} ->
      total = group |> Enum.map(&elem(&1, 3)) |> Enum.sum()
      Dungeons.link_creature(event, card, total, sync: false)

      for {_, _, level_id, count} <- group, level_id != event.level_id do
        Dungeons.shift_creature(st.user, level_id, card, -count)
        Dungeons.shift_creature(st.user, event.level_id, card, count)
      end
    end)

    Map.put(st, :creature_links, [])
  end

  # Objets rattachés au lieu où le livre les place (« O8 : la corne de
  # Balmytria ») ; un lieu rangé sur un autre plan y emmène ses objets.
  defp link_items(st, dungeon) do
    by_title = Map.new(Dungeons.list_events(dungeon), &{event_key(&1.title), &1})

    for {level_id, card, entry} <- Enum.reverse(st[:item_links] || []),
        label <- String.split(entry["location"] || "", " ; ", trim: true),
        event = by_title[event_key(label)],
        uniq: true do
      {event, card, level_id}
    end
    |> Enum.each(fn {event, card, level_id} ->
      Dungeons.link_item(event, card, true, sync: false)

      if level_id != event.level_id do
        Dungeons.shift_item(st.user, event.level_id, card, :add)
        Dungeons.shift_item(st.user, level_id, card, :remove)
      end
    end)

    Map.put(st, :item_links, [])
  end

  defp creature_places(creature) do
    case creature["locations"] do
      [%{} | _] = places ->
        for p <- places, is_binary(p["location"]), do: {p["location"], p["count"] || 1}

      _ ->
        case String.split(creature["location"] || "", " ; ", trim: true) do
          [one] -> [{one, creature["count"] || 1}]
          many -> Enum.map(many, &{&1, 1})
        end
    end
  end

  defp event_key(title),
    do: title |> String.slice(0, 120) |> String.trim() |> String.downcase()

  # Tableaux cités par la carte (fiche ou objet) : rattachés à elle.
  defp link_tables(st, card, ids) when is_list(ids) and ids != [] do
    {st, tables} =
      Enum.reduce(ids, {st, []}, fn id, {st, acc} ->
        {st, table} = table_card(st, id)
        {st, if(table, do: acc ++ [table.id], else: acc)}
      end)

    case Cards.link_tables(card, tables) do
      {:ok, card} -> {st, card}
      _ -> {st, card}
    end
  end

  defp link_tables(st, card, _ids), do: {st, card}

  # Tableaux de référence d'une fiche ou d'un objet, ajoutés au même niveau.
  defp add_tables(st, dungeon_id, level_id, ids, role) do
    Enum.reduce(ids || [], st, fn id, st ->
      {st, table} = table_card(st, id)

      if table,
        do:
          Dungeons.add_card(
            st.user,
            Dungeons.get_level(st.user, dungeon_id, level_id),
            table.id,
            role
          )

      st
    end)
  end

  defp table_card(st, id) do
    case Map.fetch(st.cache, {:table, id}) do
      {:ok, card} ->
        {st, card}

      :error ->
        card =
          case Enum.find(st.tables, &(&1["id"] == id)) do
            nil ->
              nil

            t ->
              {:ok, card} =
                Cards.create_card(st.user, %{
                  kind: "table",
                  name: String.slice(t["name"], 0, 160),
                  data: %{
                    "meta" => "#{t["group"] || "Tableau"} (p. #{book_page(st, t)})",
                    "text" => t["text"],
                    "source" => st.import.filename
                  }
                })

              card
          end

        {%{st | cache: Map.put(st.cache, {:table, id}, card)}, card}
    end
  end

  # Créature nommée (« Héléka », une guenaude marine) : un PNJ à son nom, avec
  # les statistiques et l'image de la créature, ou sa fiche de personnage si le
  # livre en a une. Un seul par nom, même cité dans plusieurs niveaux.
  defp named_card(st, %Cards.Card{kind: "monster"} = base, named) when is_binary(named) do
    key = Analyzer.normalize_name(named)

    character =
      st.statblocks
      |> Map.values()
      |> Enum.find(fn sb ->
        sb["character"] != nil and String.starts_with?(Analyzer.normalize_name(sb["name"]), key)
      end)

    cond do
      character != nil ->
        card_from_statblock(st, character)

      card = st.cache[{:named, key}] ->
        {st, card}

      true ->
        {:ok, card} =
          Cards.create_card(st.user, %{
            kind: "minor_npc",
            name: String.slice(named, 0, 160),
            # Même image que le monstre : dos uniforme pour les distinguer.
            plain_back: true,
            data: %{"notes" => book_notes(st, "named:" <> key)}
          })

        # Statistiques et illustration du monstre : son profil.
        card =
          case Cards.set_base(card, base) do
            {:ok, card} -> card
            _ -> card
          end

        # Son portrait légendé dans le livre (« Le Maître des Ombres »).
        card =
          with key when is_binary(key) <- st.portraits[named],
               {:ok, path} <- image_path(st.import, key),
               {:ok, card} <-
                 Cards.set_image(card, path, %{credit: "Illustration : #{st.import.filename}"}),
               {:ok, card} <- Cards.update_card(card, %{plain_back: false}) do
            card
          else
            _ -> card
          end

        {%{st | cache: Map.put(st.cache, {:named, key}, card)}, card}
    end
  end

  defp named_card(st, card, _named), do: {st, card}

  defp card_from_statblock(st, sb) do
    case st.cache[{:sb, sb["id"]}] do
      nil ->
        parsed = Parser.parse(sb["text"], "monster")
        kind = if sb["kind"] == "npc", do: "npc", else: "monster"

        {:ok, card} =
          Cards.create_card(st.user, %{
            kind: kind,
            name: String.slice(card_name(parsed.name, sb), 0, 160),
            data:
              parsed.data
              |> Map.put("source", present(parsed.data["source"], st.import.filename))
              |> Map.put("variant_rule", sb["variant_rule"])
              |> Map.put("notes", book_notes(st, sb["id"]))
          })

        card =
          with key when is_binary(key) <- sb["image"],
               {:ok, path} <- image_path(st.import, key),
               {:ok, card} <-
                 Cards.set_image(card, path, %{credit: "Illustration : #{st.import.filename}"}) do
            card
          else
            _ -> card
          end

        # Pas d'image dans le livre : celle de la fiche 2014 d'AideDD (créatures
        # génériques seulement, pas les personnages du livre).
        card =
          if st[:aidedd_images] == true and is_nil(card.image_path) and sb["character"] == nil and
               sb["kind"] != "npc",
             do: image_2014(card, card.name),
             else: card

        {st, card} = link_tables(st, card, sb["tables"])
        {%{st | cache: Map.put(st.cache, {:sb, sb["id"]}, card)}, card}

      card ->
        {st, card}
    end
  end

  defp aidedd_image(card, %{image_url: url}) when is_binary(url), do: download_image(card, url)

  # Version 2024 sans illustration : celle de la fiche 2014.
  defp aidedd_image(card, _parsed), do: image_2014(card, card.name)

  defp image_2014(card, name) do
    case AideDD.image_2014(name) do
      {:ok, url} -> download_image(card, url)
      _ -> card
    end
  end

  defp download_image(card, url) do
    with {:ok, path} <- AideDD.download_image(url) do
      try do
        case Cards.set_image(card, path, %{credit: "Illustration : AideDD (#{url})"}) do
          {:ok, card} -> card
          _ -> card
        end
      after
        File.rm(path)
      end
    else
      _ -> card
    end
  end

  # Noms des monstres AideDD 2024, pour reconnaître les créatures citées sans
  # renvoi (« quatre méphites de vapeur »). Vide si AideDD est injoignable.
  defp aidedd_item_names do
    case AideDD.item_index() do
      {:ok, index} -> Enum.map(index, &elem(&1, 0))
      _ -> []
    end
  end

  # Avec les noms de 2014 (« Homme-lézard », « Homme-lézard, chaman ») : les
  # livres de 2014 les citent, et l'import prend alors la fiche 2014.
  defp aidedd_monster_names do
    for index <- [AideDD.index(), AideDD.index_2014()],
        {:ok, list} <- [index],
        {name, _} <- list,
        uniq: true,
        do: name
  end

  defp card_from_aidedd(st, name) do
    key = {:aidedd, Analyzer.normalize_name(name)}

    case Map.fetch(st.cache, key) do
      {:ok, card} ->
        {st, card}

      :error ->
        # Version 2024 d'abord, sinon la fiche 2014 (« Guerrier tribal »).
        found =
          case AideDD.lookup_monster(name) do
            {:error, :not_found} -> AideDD.lookup_monster_2014(name)
            other -> other
          end

        case found do
          {:ok, parsed} ->
            # Deux noms pour la même fiche (« vétéran », « combattant vétéran ») :
            # une seule carte.
            url_key = {:aidedd_url, parsed.source_url}

            {st, card} =
              case st.cache[url_key] do
                nil ->
                  {:ok, card} =
                    Cards.create_card(st.user, %{
                      kind: parsed.kind,
                      name: String.slice(parsed.name, 0, 160),
                      data: parsed.data,
                      source_url: parsed.source_url
                    })

                  card = if st[:aidedd_images], do: aidedd_image(card, parsed), else: card
                  {%{st | cache: Map.put(st.cache, url_key, card)}, card}

                card ->
                  {st, card}
              end

            {%{st | cache: Map.put(st.cache, key, card)}, card}

          {:error, :not_found} ->
            {%{st | cache: Map.put(st.cache, key, nil)}, nil}

          {:error, _} ->
            st =
              if st.cache[:aidedd_down],
                do: st,
                else:
                  warn(
                    st,
                    "AideDD injoignable : versions 2024 non récupérées, fiches du livre utilisées."
                  )

            {%{st | cache: Map.put(st.cache, :aidedd_down, true)}, nil}
        end
    end
  end

  # Numéro imprimé dans le livre (et non la page du PDF).
  # Ce que le livre dit du personnage, aux pages du livre imprimé.
  defp book_notes(st, key) do
    for n <- (st.import.analysis["notes"] || %{})[key] || [] do
      %{"page" => book_page(st, n), "text" => n["text"], "source" => note_source(st, n)}
    end
  end

  # Où lire la note dans le livre importé : « import:page:dpi:x:y:x1:y1 » (page
  # du PDF, cadre du paragraphe en pixels à `dpi`, x1 vide si inconnu).
  defp note_source(st, %{"page" => page, "box" => %{} = box}) when is_integer(page) do
    dpi = if st.import.analysis["mode"] == "text", do: 72, else: 200
    coord = fn v -> if is_number(v), do: to_string(round(v)), else: "" end

    Enum.join(
      [st.import.id, page, dpi | Enum.map(~w(x y x1 y1), &coord.(box[&1]))],
      ":"
    )
  end

  defp note_source(_st, _note), do: nil

  defp book_page(st, %{"page" => page}) when is_integer(page),
    do: page - (st.import.analysis["page_offset"] || 0)

  defp book_page(_st, _creature), do: nil

  defp warn_missing(st, name, where, page) do
    key = {:missing, Analyzer.normalize_name(name)}

    if st.cache[key] do
      st
    else
      st =
        warn(
          st,
          "Introuvable (ni sur AideDD, 2024 ou 2014, ni dans le livre) : « #{name} » (#{where}#{if page, do: ", p. #{page}"}). Créez sa fiche à la main."
        )

      %{st | cache: Map.put(st.cache, key, true)}
    end
  end

  # Une carte par objet du livre, même cité dans plusieurs donjons.
  defp book_item_card(st, nil), do: {st, nil}

  defp book_item_card(st, item) do
    key = {:book_item, item["id"]}

    case st.cache[key] do
      nil ->
        {st, card} = link_tables(st, card_from_item(st, item), item["tables"])
        {%{st | cache: Map.put(st.cache, key, card)}, card}

      card ->
        {st, card}
    end
  end

  # Objet magique d'AideDD (« Armure de mithral ») : une carte par fiche.
  defp aidedd_item_card(st, name) do
    key = {:aidedd_item, name}

    case Map.fetch(st.cache, key) do
      {:ok, card} ->
        {st, card}

      :error ->
        card =
          case AideDD.lookup_item(name) do
            {:ok, parsed} ->
              {:ok, card} =
                Cards.create_card(st.user, %{
                  kind: "item",
                  name: String.slice(parsed.name, 0, 160),
                  data: parsed.data,
                  source_url: parsed.source_url
                })

              if st[:aidedd_images] and is_binary(parsed[:image_url]),
                do: download_image(card, parsed.image_url),
                else: card

            _ ->
              nil
          end

        {%{st | cache: Map.put(st.cache, key, card)}, card}
    end
  end

  # Nom de la carte : celui du bloc, sauf s'il est en capitales (« SYDON ») ;
  # alors le nom mis en forme par l'analyse (« Sydon »).
  defp card_name(parsed, entry) do
    name = present(parsed, entry["name"])

    if String.upcase(name) == name and is_binary(entry["title"]) and entry["title"] != "",
      do: entry["title"],
      else: name
  end

  defp card_from_item(st, item) do
    parsed = Parser.parse(item["text"], "item")

    {:ok, card} =
      Cards.create_card(st.user, %{
        kind: "item",
        name: String.slice(card_name(parsed.name, item), 0, 160),
        data: Map.put(parsed.data, "source", present(parsed.data["source"], st.import.filename))
      })

    # Illustration de l'objet dans le livre, s'il y en a une.
    with key when is_binary(key) <- item["image"],
         {:ok, path} <- image_path(st.import, key),
         {:ok, card} <-
           Cards.set_image(card, path, %{credit: "Illustration : #{st.import.filename}"}) do
      card
    else
      _ -> card
    end
  end

  defp present(v, default), do: if(is_binary(v) and String.trim(v) != "", do: v, else: default)

  defp warn(st, message), do: %{st | warnings: [message | st.warnings]}
end
