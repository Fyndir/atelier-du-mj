defmodule AtelierMj.Orders do
  @moduledoc """
  Commande d'une campagne ou d'un donjon en **boîte de jeu imprimée** chez The
  Game Crafter (TGC).

  La commande, en tâche de fond :

  1. ouvre une session TGC avec l'identifiant et le mot de passe saisis (le mot
     de passe n'est ni enregistré ni journalisé) et la clé d'API de
     l'instance (`TGC_API_KEY_ID`) ;
  2. crée un jeu dans le compte de l'utilisateur ;
  3. rend chaque pièce en PNG à 300 ppp (`Renderer`) et l'envoie :
     - les **plans** à l'échelle, **chacun sur une seule pièce** : le plus petit
       plateau ou tapis où il tient (8×8, 10×10, 9×18, 20×20 po) ; au-delà, il
       est découpé en plateaux de 10×10 po ;
     - les **cartes** (PNJ, monstres, objets, points d'intérêt) dans un deck au format
       choisi, la carte d'aide du MJ dans un deck mini ;
     - les **jetons** de 1 po en jetons prédécoupés, en quantité ;
     - la **boîte** avec la couverture du livre (ou un dessus générique) ;
     - des **feutres effaçables** (pièces du catalogue TGC) ;
  4. donne le lien de l'éditeur du jeu chez TGC : l'utilisateur vérifie les
     épreuves, le met au panier (« Buy ») et paie sur leur site.

  Le vernis UV, qui rend les pièces effaçables, s'active sur la page du jeu
  chez TGC (« Surfacing ») : leur API ne l'expose pas.
  """

  import Ecto.Query, only: [from: 2]
  require Logger

  alias AtelierMj.{Campaigns, Cards, Dungeons, Repo, Storage, Tokens}
  alias AtelierMj.Orders.{Order, Punchout}
  alias AtelierMjWeb.CardComponents

  @deck_identity %{"poker" => "PokerDeck", "mini" => "MiniDeck", "tarot" => "TarotDeck"}
  # Supports d'un plan si le catalogue de l'imprimeur est illisible (dimensions finies, en pouces).
  @default_boards [
    {"BiFoldMat", 8, 8},
    {"LargeSquareBoard", 10, 10},
    {"BiFoldBoard", 9, 18},
    {"LargeQuadFoldBoard", 20, 20},
    {"SixFoldBoard", 27, 18}
  ]
  @box_identities ~w(LargeStoutBoxTop LargePrototypeBox)
  # Jetons prédécoupés standard : {forme, côté en pouces} → identité TGC.
  @chits %{
    {"square", 0.5} => "SmallSquareChit",
    {"square", 0.75} => "MediumSquareChit",
    {"square", 1.0} => "LargeSquareChit",
    {"circle", 0.5} => "SmallCircleChit",
    {"circle", 0.75} => "MediumCircleChit",
    {"circle", 1.0} => "LargeCircleChit"
  }
  @punchout_identity "CustomLargePunchout"
  # Quantité maximale d'une pièce chez l'imprimeur.
  @max_quantity 99

  @doc """
  Jeton standard de l'imprimeur pour ce jeton (même forme, même taille), ou nil :
  il ira alors sur une planche prédécoupée sur mesure.
  """
  def chit_for(token, identities \\ Map.values(@chits)) do
    Enum.find_value(@chits, fn {{shape, side}, id} ->
      if token.shape == shape and abs(token.width_in - side) < 0.05 and
           abs(token.height_in - side) < 0.05 and id in identities,
         do: id
    end)
  end

  @doc "Répartition des jetons : `{standard, sur planches, trop grands}`."
  def split_tokens(tokens, identities \\ Map.values(@chits)) do
    {chits, rest} = Enum.split_with(tokens, &chit_for(&1.token, identities))
    {punch, big} = Enum.split_with(rest, &Punchout.fits?(&1.token))
    {chits, punch, big}
  end

  defp punchout_sheets(items),
    do: items |> Enum.map(&{&1.token, &1.quantity}) |> Punchout.layout()

  @doc false
  def chunks(q) when q <= @max_quantity, do: [q]
  def chunks(q), do: [@max_quantity | chunks(q - @max_quantity)]

  # --- Configuration -----------------------------------------------------------------------------

  @doc "Clé d'API TGC de l'instance (`TGC_API_KEY_ID`), ou nil."
  def api_key_id, do: Application.get_env(:atelier_mj, :tgc_api_key_id)

  @doc "Raison pour laquelle la commande est indisponible, ou nil."
  def unavailable_reason do
    cond do
      api_key_id() in [nil, ""] ->
        "La commande n'est pas configurée : l'administrateur doit définir TGC_API_KEY_ID."

      not renderer().available?() ->
        "Le rendu des pièces (Chromium) n'est pas installé sur le serveur."

      true ->
        nil
    end
  end

  defp printer, do: Application.get_env(:atelier_mj, :printer, AtelierMj.Orders.GameCrafter)
  defp renderer, do: Application.get_env(:atelier_mj, :renderer, AtelierMj.Orders.Renderer)

  # --- Commandes ---------------------------------------------------------------------------------

  def list_orders(user, subject, subject_id) do
    Repo.all(
      from o in Order,
        where: o.user_id == ^user.id and o.subject == ^subject and o.subject_id == ^subject_id,
        order_by: [desc: o.id]
    )
  end

  def get_order(user, id), do: Repo.get_by(Order, id: id, user_id: user.id)

  def topic(%Order{id: id}), do: "print_order:#{id}"

  @doc """
  Lance une commande. `params` : `"username"`, `"password"` (non conservé),
  `"format"` (poker, mini, tarot), `"markers"` (« true » : feutres effaçables).
  """
  def start_order(user, subject, subject_id, params) do
    with nil <- unavailable_reason(),
         {:ok, contents} <- contents(user, subject, subject_id),
         {:ok, order} <-
           %Order{user_id: user.id}
           |> Order.changeset(%{
             subject: subject,
             subject_id: subject_id,
             name: contents.name,
             status: "pending",
             options:
               %{
                 "format" =>
                   if(params["format"] in Map.keys(@deck_identity),
                     do: params["format"],
                     else: "poker"
                   ),
                 "markers" => params["markers"] in [true, "true"],
                 "players" => players_param(params["players"])
               }
               |> put_replaced(user, params)
           })
           |> Repo.insert() do
      creds = {to_string(params["username"]), to_string(params["password"])}
      Logger.info("Commande de boîte : #{subject} #{subject_id}", event: :print_order_started)
      run(fn -> process(user, order, creds) end)
      {:ok, order}
    else
      reason when is_binary(reason) -> {:error, reason}
      {:error, _} = e -> e
    end
  end

  # Régénération : le jeu de la commande précédente est supprimé chez
  # l'imprimeur une fois le nouveau prêt (case « remplacer » cochée).
  defp put_replaced(options, user, %{"replace" => id, "delete_previous" => "true"}) do
    case get_order(user, id) do
      %Order{game_id: game} when is_binary(game) -> Map.put(options, "replaces", game)
      _ -> options
    end
  end

  defp put_replaced(options, _user, _params), do: options

  defp run(fun) do
    if Application.get_env(:atelier_mj, :sync_jobs),
      do: fun.(),
      else: Task.Supervisor.start_child(AtelierMj.TaskSupervisor, fun)
  end

  defp progress(order, attrs) do
    {:ok, order} = order |> Order.changeset(attrs) |> Repo.update()
    Phoenix.PubSub.broadcast(AtelierMj.PubSub, topic(order), {:print_order, order})
    order
  end

  # --- Contenu de la boîte -----------------------------------------------------------------------

  @doc """
  Ce que contient la boîte : plans, jetons (quantités cumulées), cartes,
  points d'intérêt par donjon et couverture.
  """
  def contents(user, "dungeon", id) do
    case Dungeons.get_dungeon(user, id) do
      nil ->
        {:error, :not_found}

      d ->
        # L'image choisie pour le donjon, sinon la couverture du livre.
        book_cover =
          with cid when is_integer(cid) <- d.campaign_id,
               %{cover_path: path} <- Campaigns.get_campaign(user, cid),
               do: path

        cover = d.cover_path || book_cover
        source = if d.cover_path, do: {:dungeon, d.id}, else: {:campaign, d.campaign_id}

        {:ok, user |> gather(d.name, [d], [], cover) |> Map.put(:cover_source, source)}
    end
  end

  def contents(user, "campaign", id) do
    case Campaigns.get_campaign(user, id) do
      nil ->
        {:error, :not_found}

      c ->
        dungeons =
          c.dungeons |> Enum.map(&Dungeons.get_dungeon(user, &1.id)) |> Enum.reject(&is_nil/1)

        {:ok,
         user
         |> gather(c.name, dungeons, Campaigns.campaign_cards(user, c), c.cover_path)
         |> Map.put(:cover_source, {:campaign, c.id})}
    end
  end

  def contents(_, _, _), do: {:error, :not_found}

  @doc """
  Contenu de la boîte avec les joueurs choisis à la commande (`options["players"]`) :
  le pion de chacun (son jeton, créé au besoin), et sa carte si elle est demandée.
  """
  def contents(user, subject, id, options) do
    with {:ok, contents} <- contents(user, subject, id) do
      {:ok, add_players(user, contents, (options || %{})["players"] || [])}
    end
  end

  defp add_players(user, contents, players) do
    chosen =
      for %{"id" => id} = p <- players,
          %Cards.Card{kind: "player"} = card <- [Cards.get_card(user, id)],
          do: {card, p["card"] == true}

    pawns =
      for {card, _} <- chosen,
          {:ok, token} <- [Tokens.create_token_from_card(user, card)],
          not Enum.any?(contents.tokens, &(&1.token.id == token.id)),
          do: %{token: token, quantity: 1, double_sided: false}

    known = MapSet.new(contents.cards, & &1.id)
    cards = for {card, true} <- chosen, card.id not in known, do: card

    %{
      contents
      | tokens: Enum.sort_by(contents.tokens ++ pawns, & &1.token.name),
        cards: contents.cards ++ cards
    }
    |> Map.put(:players, Enum.map(chosen, fn {card, with_card} -> {card.name, with_card} end))
  end

  @doc """
  Joueurs choisis dans le formulaire de commande
  (`%{"12" => %{"pawn" => "true", "card" => "true"}}`) : `[%{"id", "card"}]`.
  """
  def players_param(params) when is_map(params) do
    for {id, p} <- params,
        is_map(p),
        p["pawn"] == "true",
        {id, ""} <- [Integer.parse(to_string(id))],
        do: %{"id" => id, "card" => p["card"] == "true"}
  end

  def players_param(_), do: []

  defp gather(user, name, dungeons, extra_cards, cover) do
    levels = Enum.flat_map(dungeons, fn d -> Enum.map(d.levels, &{d, &1}) end)

    maps =
      for {d, l} <- levels, l.map != nil, l.map.cell_w_px != nil do
        %{map: l.map, label: AtelierMj.Dungeons.label(d.name, l.name)}
      end

    uncalibrated =
      for {d, l} <- levels,
          l.map != nil,
          l.map.cell_w_px == nil,
          do: AtelierMj.Dungeons.label(d.name, l.name)

    tokens =
      levels
      |> Enum.flat_map(fn {_d, l} ->
        Tokens.sheet_entries(user, Dungeons.level_sheet(user, l))
      end)
      |> Enum.group_by(fn {t, _, _} -> t.id end)
      |> Enum.map(fn {_, [{t, _, _} | _] = entries} ->
        %{
          token: t,
          quantity: entries |> Enum.map(&elem(&1, 1)) |> Enum.sum(),
          double_sided: Enum.any?(entries, &elem(&1, 2))
        }
      end)
      |> Enum.sort_by(& &1.token.name)

    card_ids =
      levels
      |> Enum.flat_map(fn {_, l} -> l.card_ids ++ l.item_ids ++ l.table_ids end)
      |> Kernel.++(Enum.map(extra_cards, & &1.id))
      |> Enum.uniq()

    events = for d <- dungeons, evs = Dungeons.list_events(d), evs != [], do: {d, evs}

    %{
      name: name,
      dungeons: dungeons,
      maps: maps,
      uncalibrated: uncalibrated,
      tokens: tokens,
      cards: with_tables(user, Cards.get_cards(user, card_ids)),
      events: events,
      cover: cover
    }
  end

  # Tableaux de référence rattachés aux cartes (domaines d'un dieu, rumeurs
  # d'un PNJ) : rangés sur aucun niveau, ils partent avec leur carte.
  defp with_tables(user, cards) do
    ids = MapSet.new(cards, & &1.id)

    tables =
      cards
      |> Enum.flat_map(&(&1.table_ids || []))
      |> Enum.uniq()
      |> Enum.reject(&MapSet.member?(ids, &1))

    cards ++ Cards.get_cards(user, tables)
  end

  @doc """
  Dimensions d'un plan à l'échelle, en pouces : le plateau choisi sur la map
  (sans les colonnes et lignes écartées), sinon l'image entière.
  """
  def map_size_in(map) do
    case AtelierMj.Maps.board(map) do
      %{width_in: w, height_in: h} -> {Float.round(w, 2), Float.round(h, 2)}
      nil -> image_size_in(map)
    end
  end

  defp image_size_in(map) do
    w = map.width_px / map.cell_w_px * map.cell_size_in
    h = map.height_px / map.cell_h_px * map.cell_size_in
    {Float.round(w, 2), Float.round(h, 2)}
  end

  @doc """
  Support d'un plan : `{:single, identité, rotation?}` pour le plus petit
  plateau où il tient entier à l'échelle, sinon
  `{:tiles, identité, colonnes, lignes, {largeur, hauteur}, rotation?}` : le
  plan découpé en morceaux de la taille du plateau qui en demande le moins
  (à nombre égal, celui qui gâche le moins de surface), éventuellement tourné.
  `available` : identités proposées par TGC.
  """
  def board_for({w, h}, boards \\ @default_boards) do
    fits =
      boards
      |> Enum.sort_by(fn {_, bw, bh} -> bw * bh end)
      |> Enum.find_value(fn {id, bw, bh} ->
        cond do
          w <= bw + 0.01 and h <= bh + 0.01 -> {:single, id, false}
          h <= bw + 0.01 and w <= bh + 0.01 -> {:single, id, true}
          true -> nil
        end
      end)

    fits || tiles_for({w, h}, boards)
  end

  defp tiles_for({w, h}, boards) do
    for {id, bw, bh} <- boards,
        {tw, th, rot} <- [{bw, bh, false}, {bh, bw, true}],
        cols = ceil((w - 0.01) / tw),
        rows = ceil((h - 0.01) / th) do
      {{cols * rows, cols * rows * bw * bh, rot},
       {:tiles, id, cols, rows, {tw * 1.0, th * 1.0}, rot}}
    end
    |> Enum.min_by(&elem(&1, 0))
    |> elem(1)
  end

  @doc """
  Plateaux et tapis rectangulaires du catalogue de l'imprimeur :
  `[{identité, largeur, hauteur}]` en pouces (catalogue relu une fois par jour).
  """
  def boards do
    case catalog() do
      {:ok, products} ->
        case boards_from(products) do
          [] -> @default_boards
          list -> list
        end

      _ ->
        @default_boards
    end
  end

  @doc false
  def boards_from(products) do
    for p <- products,
        id = p["identity"],
        is_binary(id),
        id =~ ~r/(Board|Mat)$/,
        not (id =~ ~r/Hex|Flower|Spinner|Strip|Domino|Invader|DualLayer|USGame|Accordion|Screen/),
        [w, h | _] <- [p["finished_inches"] || get_in(p, ["size", "finished_inches"]) || []],
        {w, _} <- [Float.parse(to_string(w))],
        {h, _} <- [Float.parse(to_string(h))],
        do: {id, w, h}
  end

  defp catalog do
    now = System.monotonic_time(:second)

    case :persistent_term.get({__MODULE__, :catalog}, nil) do
      {at, list} when now - at < 86_400 ->
        {:ok, list}

      _ ->
        with {:ok, list} when list != [] <- printer().products() do
          :persistent_term.put({__MODULE__, :catalog}, {now, list})
          {:ok, list}
        end
    end
  rescue
    _ -> {:error, :catalog}
  end

  @doc "Résumé lisible du contenu (pour la fenêtre de commande)."
  def summary(contents, format) do
    available = boards()
    {chits, punch, big} = split_tokens(contents.tokens, chit_identities())

    boards =
      Enum.map(contents.maps, fn %{map: m, label: label} ->
        size = map_size_in(m)

        case board_for(size, available) do
          {:single, id, _} ->
            "#{label} : #{board_label(id, available)} (plan #{fmt_in(size)})"

          {:tiles, id, c, r, _, _} ->
            "#{label} : #{c * r} × #{board_label(id, available)} (plan #{fmt_in(size)}, trop grand pour une seule pièce)"
        end
      end)

    %{
      boards: boards,
      cards:
        length(contents.cards) +
          Enum.sum(Enum.map(contents.events, fn {_, evs} -> length(evs) end)),
      gm_cards:
        Enum.sum(
          Enum.map(contents.events, fn {d, evs} -> length(CardComponents.gm_cards(d, evs)) end)
        ),
      tokens: Enum.sum(Enum.map(chits, & &1.quantity)),
      punch_tokens: Enum.sum(Enum.map(punch, & &1.quantity)),
      punch_sheets: length(punchout_sheets(punch)),
      big_tokens: Enum.map(big, & &1.token.name),
      uncalibrated: contents.uncalibrated,
      format: format,
      cover?: contents.cover != nil,
      cover_label:
        cond do
          contents.cover == nil -> "dessus générique (titre)"
          match?({:dungeon, _}, contents[:cover_source]) -> "image choisie pour le donjon"
          true -> "couverture du livre"
        end
    }
  end

  @doc "Support du plan dans la boîte commandée, en clair (plateaux par défaut)."
  def board_hint(size) do
    case board_for(size) do
      {:single, id, _} -> board_label(id, @default_boards)
      {:tiles, id, c, r, _, _} -> "#{c * r} × #{board_label(id, @default_boards)}"
    end
  end

  defp board_label(id, boards) do
    kind = if id =~ ~r/Mat$/, do: "tapis", else: "plateau"

    case List.keyfind(boards, id, 0) do
      {_, w, h} -> "#{kind} #{num(w)}×#{num(h)} po"
      nil -> kind
    end
  end

  defp num(v) when v == trunc(v), do: Integer.to_string(trunc(v))
  defp num(v), do: :erlang.float_to_binary(v * 1.0, decimals: 2)

  defp fmt_in({w, h}),
    do:
      "#{:erlang.float_to_binary(w * 1.0, decimals: 1)}×#{:erlang.float_to_binary(h * 1.0, decimals: 1)} po"

  # Jetons standard au catalogue de l'imprimeur (tous, s'il est illisible).
  defp chit_identities do
    case catalog() do
      {:ok, products} -> chit_identities(Map.new(products, &{&1["identity"], &1}))
      _ -> Map.values(@chits)
    end
  end

  defp chit_identities(catalog), do: Enum.filter(Map.values(@chits), &Map.has_key?(catalog, &1))

  # --- Traitement ----------------------------------------------------------------------------------

  defp process(user, order, {username, password}) do
    order =
      progress(order, %{status: "running", progress: 2, message: "Connexion à The Game Crafter…"})

    p = printer()
    {:ok, contents} = contents(user, order.subject, order.subject_id, order.options)

    work =
      Path.join(
        System.tmp_dir!(),
        "atelier-order-#{order.id}-#{System.unique_integer([:positive])}"
      )

    try do
      with {:ok, s} <- p.login(username, password, api_key_id()) |> tag(:login),
           {:ok, account} <- p.account(s),
           {:ok, designer} <- first_id(account.designer_ids, :no_designer),
           {:ok, products} <- p.products(),
           catalog = Map.new(products, &{&1["identity"], &1}),
           {:ok, game} <-
             p.create(s, "/game",
               name: String.slice("#{contents.name} (L'Atelier du MJ)", 0, 100),
               designer_id: designer
             ) do
        order =
          progress(order, %{
            progress: 8,
            game_id: game["id"],
            message: "Jeu créé, rendu des pièces…"
          })

        st = %{
          p: p,
          s: s,
          user: user,
          order: order,
          folder: account.root_folder_id,
          game: game["id"],
          catalog: catalog,
          work: work,
          warnings: []
        }

        st =
          st
          |> step(10, "Boîte…", &add_box(&1, contents))
          |> step(20, "Plans à l'échelle…", &add_maps(&1, contents))
          |> step(50, "Cartes…", &add_cards(&1, contents))
          |> step(75, "Jetons…", &add_tokens(&1, contents))
          |> step(88, "Feutres effaçables…", &add_markers(&1))

        # Panier créé par l'API : TGC le laisse vide. On ouvre l'éditeur du jeu,
        # où « Buy » le met dans le panier du compte (au prix coûtant).
        cart_url = "https://www.thegamecrafter.com/make/games/#{game["id"]}"
        st = replace_previous(st)

        warnings =
          Enum.reverse(st.warnings) ++
            [
              "Pour écrire au feutre effaçable sur les pièces, activez « Surfacing › UV coating » sur la page du jeu chez The Game Crafter avant de payer."
            ]

        progress(st.order, %{
          status: "done",
          progress: 100,
          cart_url: cart_url,
          warnings: warnings,
          message:
            "Jeu prêt dans votre compte The Game Crafter : ouvrez-le, vérifiez les épreuves puis cliquez sur « Buy » pour le mettre au panier."
        })

        Logger.info("Commande de boîte prête (jeu #{game["id"]})", event: :print_order_ready)
      else
        {:error, reason} -> fail(order, reason)
      end
    rescue
      e ->
        Logger.error("Commande de boîte en échec : #{Exception.message(e)}",
          event: :print_order_failed
        )

        fail(order, :crash)
    after
      File.rm_rf(work)
    end
  end

  defp tag({:error, _}, :login), do: {:error, :login}
  defp tag(ok, _), do: ok

  defp first_id([id | _], _), do: {:ok, id}
  defp first_id(_, reason), do: {:error, reason}

  defp step(st, pct, message, fun) do
    order = progress(st.order, %{progress: pct, message: message})
    fun.(%{st | order: order})
  end

  defp replace_previous(%{order: %{options: %{"replaces" => old}}} = st) when is_binary(old) do
    case st.p.delete_game(st.s, old) do
      :ok -> warn(st, "Ancien jeu supprimé chez The Game Crafter.")
      _ -> warn(st, "Ancien jeu non supprimé : supprimez-le sur le site de The Game Crafter.")
    end
  end

  defp replace_previous(st), do: st

  defp warn(st, msg), do: %{st | warnings: [msg | st.warnings]}

  defp fail(order, reason) do
    message =
      case reason do
        :login ->
          "Connexion refusée par The Game Crafter : vérifiez l'identifiant, le mot de passe et que votre compte est « développeur »."

        :no_designer ->
          "Votre compte The Game Crafter n'a pas de profil de designer : créez-en un sur leur site, puis recommencez."

        {:tgc, msg} ->
          "The Game Crafter a refusé la demande : #{msg}"

        {:network, _} ->
          "The Game Crafter est injoignable. Réessayez plus tard."

        {:render, _} ->
          "Le rendu des pièces a échoué (Chromium)."

        _ ->
          "La commande a échoué."
      end

    Logger.warning("Commande de boîte en échec : #{inspect(reason)}", event: :print_order_failed)
    progress(order, %{status: "failed", message: message})
  end

  # --- Pièces ---------------------------------------------------------------------------------------

  defp render!(st, path, name) do
    url = AtelierMjWeb.Export.url(st.user, path)

    case renderer().render(url, st.work, name) do
      {:ok, pngs} -> pngs
      {:error, reason} -> throw({:render, reason})
    end
  end

  defp upload!(st, png, name, fields \\ []) do
    case st.p.upload(st.s, st.folder, png, name, fields) do
      {:ok, %{"id" => id}} -> id
      {:error, reason} -> throw({:upload, reason})
    end
  end

  defp create!(st, path, params) do
    case st.p.create(st.s, path, params) do
      {:ok, %{"id" => id}} -> id
      {:error, reason} -> throw({:create, reason})
    end
  end

  # Le parent (deck, lot de jetons, plateau en plusieurs pièces) reprend le dos
  # de son premier élément ; sans cette validation, TGC le signale « not proofed ».
  defp proof_back!(st, create_api, id) do
    case st.p.update(st.s, "#{create_api}/#{id}", has_proofed_back: 1) do
      {:ok, _} -> :ok
      {:error, reason} -> throw({:create, reason})
    end
  end

  defp product(st, identity), do: st.catalog[identity]

  defp px(prod), do: prod["size"]["pixels"]

  defp guarded(st, label, fun) do
    fun.(st)
  catch
    {kind, reason} ->
      Logger.warning("Commande : #{label} impossible (#{kind} #{inspect(reason)})",
        event: :print_order_part_failed
      )

      warn(st, "#{label} : non ajouté (#{describe(kind, reason)}).")
  end

  defp describe(_kind, {:tgc, msg}), do: msg
  defp describe(:render, _), do: "rendu impossible"
  defp describe(_, _), do: "erreur de l'imprimeur"

  defp add_box(st, contents) do
    guarded(st, "Boîte", fn st ->
      case Enum.find(@box_identities, &product(st, &1)) do
        nil ->
          warn(
            st,
            "Aucune boîte à dessus imprimé proposée par l'imprimeur : choisissez-la sur leur site."
          )

        identity ->
          [w, h] = px(product(st, identity))

          [top | _] =
            render!(
              st,
              "/export/box?" <> URI.encode_query(order: st.order.id, pw: w, ph: h),
              "box"
            )

          top_id = upload!(st, top, "Boîte — dessus")

          create!(st, product(st, identity)["create_api"],
            name: "Boîte",
            identity: identity,
            game_id: st.game,
            top_id: top_id,
            has_proofed_top: 1
          )

          if contents.cover == nil,
            do: warn(st, "Pas de couverture de livre : la boîte a un dessus générique."),
            else: st
      end
    end)
  end

  defp add_maps(st, contents) do
    available = st.catalog |> Map.values() |> boards_from()
    available = if available == [], do: @default_boards, else: available

    st =
      Enum.reduce(contents.uncalibrated, st, fn label, st ->
        warn(st, "Plan « #{label} » non calibré : ignoré.")
      end)

    Enum.reduce(contents.maps, st, fn %{map: map, label: label}, st ->
      guarded(st, "Plan « #{label} »", fn st ->
        size = map_size_in(map)

        case board_for(size, available) do
          {:single, identity, rotate} ->
            add_board(st, identity, label, map, rotate: rotate)

          {:tiles, identity, cols, rows, tile, rot} ->
            st =
              warn(
                st,
                "Plan « #{label} » (#{fmt_in(size)}) trop grand pour une seule pièce : #{cols * rows} × #{board_label(identity, available)}."
              )

            add_board(st, identity, label, map, tiles: {cols, rows, tile, rot})
        end
      end)
    end)
  end

  defp add_board(st, identity, label, map, opts) do
    prod = product(st, identity) || throw({:create, {:tgc, "support #{identity} indisponible"}})
    [w, h] = px(prod)

    query =
      [pw: w, ph: h, rotate: if(opts[:rotate], do: 1, else: 0)] ++
        case opts[:tiles] do
          {c, r, {tw, th}, rot} ->
            [cols: c, rows: r, tw: tw, th: th, trot: if(rot, do: 1, else: 0)]

          nil ->
            []
        end

    pngs = render!(st, "/export/maps/#{map.id}?" <> URI.encode_query(query), "map-#{map.id}")
    child = prod["child"]

    if child do
      set_id = create!(st, prod["create_api"], name: label, identity: identity, game_id: st.game)

      pngs
      |> Enum.with_index(1)
      |> Enum.each(fn {png, n} ->
        face = upload!(st, png, "#{label} #{n}")

        create!(st, child["create_api"], [
          {String.to_atom(child["parent_id"] || "set_id"), set_id},
          name: "#{label} #{n}",
          face_id: face,
          back_id: face,
          back_from: "Component",
          has_proofed_face: 1,
          has_proofed_back: 1
        ])
      end)

      proof_back!(st, prod["create_api"], set_id)
    else
      pngs
      |> Enum.with_index(1)
      |> Enum.each(fn {png, n} ->
        face = upload!(st, png, "#{label} #{n}")

        create!(st, prod["create_api"],
          name: "#{label} #{n}",
          identity: identity,
          game_id: st.game,
          face_id: face,
          has_proofed_face: 1
        )
      end)
    end

    st
  end

  defp add_cards(st, contents) do
    format = st.order.options["format"]
    ids = Enum.map(contents.cards, & &1.id)
    dungeon_ids = Enum.map(contents.events, fn {d, _} -> d.id end)

    st =
      add_deck(st, "Cartes", format,
        ids: Enum.join(ids, ","),
        events: Enum.join(dungeon_ids, ",")
      )

    if dungeon_ids == [],
      do: st,
      else: add_deck(st, "Aide du MJ", "mini", gm: Enum.join(dungeon_ids, ","))
  end

  defp add_deck(st, label, format, query) do
    guarded(st, "Deck « #{label} »", fn st ->
      identity = @deck_identity[format]
      prod = product(st, identity) || throw({:create, {:tgc, "deck #{identity} indisponible"}})
      [w, h] = px(prod)

      pngs =
        render!(
          st,
          "/export/cards?" <> URI.encode_query(query ++ [pw: w, ph: h]),
          "deck-#{format}-#{label |> String.length()}"
        )

      if pngs == [] do
        st
      else
        deck = create!(st, "/deck", name: label, identity: identity, game_id: st.game)

        # Pages : recto puis verso de chaque carte.
        pngs
        |> Enum.chunk_every(2)
        |> Enum.with_index(1)
        |> Enum.each(fn {[face | back], n} ->
          face_id = upload!(st, face, "#{label} #{n}")
          back_id = if back != [], do: upload!(st, hd(back), "#{label} #{n} dos")

          create!(
            st,
            "/card",
            Enum.reject(
              [
                deck_id: deck,
                name: "#{label} #{n}",
                face_id: face_id,
                back_id: back_id,
                # Sans cela, TGC met à toutes les cartes le dos du deck.
                back_from: if(back_id, do: "Card"),
                has_proofed_face: 1,
                has_proofed_back: 1
              ],
              fn {_, v} -> is_nil(v) end
            )
          )
        end)

        proof_back!(st, "/deck", deck)

        st
      end
    end)
  end

  defp add_tokens(st, contents) do
    {chits, punch, big} = split_tokens(contents.tokens, chit_identities(st.catalog))

    st =
      if big == [],
        do: st,
        else:
          warn(
            st,
            "Jetons trop grands pour une planche prédécoupée, non commandés : #{Enum.map_join(big, ", ", & &1.token.name)}."
          )

    chits
    |> Enum.group_by(&chit_for(&1.token, chit_identities(st.catalog)))
    |> Enum.sort()
    |> Enum.reduce(st, fn {identity, items}, st ->
      guarded(st, "Jetons", &add_chit_set(&1, identity, items))
    end)
    |> add_punchouts(punch)
  end

  # Un lot de jetons standard de même format ; au-delà de 99 exemplaires
  # d'un jeton, il est répété (même recto, même verso).
  defp add_chit_set(st, identity, items) do
    prod = product(st, identity)
    [w, h] = px(prod)
    ids = Enum.map_join(items, ",", & &1.token.id)
    pngs = render!(st, "/export/tokens?" <> URI.encode_query(ids: ids, pw: w, ph: h), identity)
    child = prod["child"]

    set_id =
      create!(st, prod["create_api"],
        name: "Jetons #{chit_label(identity)}",
        identity: identity,
        game_id: st.game
      )

    items
    |> Enum.zip(Enum.chunk_every(pngs, 2))
    |> Enum.each(fn {%{token: t, quantity: q}, [face, back]} ->
      face_id = upload!(st, face, t.name)
      back_id = upload!(st, back, t.name <> " dos")

      for n <- chunks(q) do
        create!(st, child["create_api"], [
          {String.to_atom(child["parent_id"] || "set_id"), set_id},
          name: t.name,
          face_id: face_id,
          back_id: back_id,
          quantity: n,
          # Dos propre à chaque jeton, pas celui du lot.
          back_from: "Component",
          has_proofed_face: 1,
          has_proofed_back: 1
        ])
      end
    end)

    proof_back!(st, prod["create_api"], set_id)
    st
  end

  defp chit_label(identity) do
    size =
      cond do
        identity =~ "Small" -> "½ po"
        identity =~ "Medium" -> "¾ po"
        true -> "1 po"
      end

    if identity =~ "Circle", do: "ronds #{size}", else: size
  end

  # Grands jetons (2 po, 3 po…) : planches prédécoupées sur mesure, recto,
  # verso et tracé de découpe. Les planches identiques sont commandées en
  # plusieurs exemplaires.
  defp add_punchouts(st, []), do: st

  defp add_punchouts(st, items) do
    guarded(st, "Grands jetons", fn st ->
      prod =
        product(st, @punchout_identity) ||
          throw({:create, {:tgc, "planches prédécoupées sur mesure indisponibles"}})

      [w, h] = px(prod)
      sheets = punchout_sheets(items)
      query = URI.encode_query(items: punchout_param(items), pw: w, ph: h)
      pngs = render!(st, "/export/punchouts?" <> query, "punchout")

      groups =
        sheets
        |> Enum.zip(Enum.chunk_every(pngs, 2))
        |> Enum.chunk_by(fn {pieces, _} -> Enum.map(pieces, &{&1.token.id, &1.x, &1.y}) end)

      File.mkdir_p!(st.work)

      groups
      |> Enum.with_index(1)
      |> Enum.each(fn {[{pieces, [face, back]} | _] = same, n} ->
        name = "Grands jetons #{n}"
        svg = Path.join(st.work, "punchout-#{n}.svg")
        File.write!(svg, Punchout.cut_svg(pieces))

        # L'imprimeur veut la taille de la pièce découpée, en pixels à 300 ppp.
        cut_id = upload!(st, svg, name <> " découpe", size: "#{w}x#{h}")
        face_id = upload!(st, face, name)
        back_id = upload!(st, back, name <> " dos")

        for q <- chunks(length(same)) do
          create!(st, prod["create_api"],
            name: name,
            identity: @punchout_identity,
            game_id: st.game,
            quantity: q,
            face_id: face_id,
            back_id: back_id,
            cut_id: cut_id,
            has_proofed_face: 1,
            has_proofed_back: 1
          )
        end
      end)

      warn(
        st,
        "Grands jetons sur #{length(sheets)} planche(s) prédécoupée(s) sur mesure : vérifiez le tracé de découpe dans l'éditeur de The Game Crafter."
      )
    end)
  end

  @doc false
  def punchout_param(items),
    do: Enum.map_join(items, ",", &"#{&1.token.id}:#{&1.quantity}")

  defp add_markers(%{order: %{options: %{"markers" => true}}} = st) do
    case st.p.find_part(st.s, "Marker, Dry-Erase") do
      {:ok, %{"id" => part_id}} ->
        case st.p.create(st.s, "/gamepart", part_id: part_id, game_id: st.game, quantity: 2) do
          {:ok, _} ->
            st

          _ ->
            warn(
              st,
              "Feutres effaçables : ajoutez-les depuis la boutique de pièces de The Game Crafter."
            )
        end

      _ ->
        warn(st, "Feutres effaçables introuvables dans le catalogue : ajoutez-les sur leur site.")
    end
  end

  defp add_markers(st), do: st

  @doc "Image de couverture (chemin absolu) d'une commande, ou nil."
  def cover_file(user, %Order{} = order) do
    with {:ok, %{cover: rel}} when is_binary(rel) <-
           contents(user, order.subject, order.subject_id),
         {:ok, path} <- Storage.absolute_path(rel) do
      path
    else
      _ -> nil
    end
  end

  @doc "Cartes de points d'intérêt et cartes du MJ des donjons donnés (pour l'export)."
  def event_cards(user, dungeon_ids, :events) do
    for id <- dungeon_ids,
        d = Dungeons.get_dungeon(user, id),
        d != nil,
        evs = Dungeons.list_events(d),
        evs != [],
        card <- CardComponents.event_cards(d, evs),
        do: card
  end

  def event_cards(user, dungeon_ids, :gm) do
    for id <- dungeon_ids,
        d = Dungeons.get_dungeon(user, id),
        d != nil,
        evs = Dungeons.list_events(d),
        evs != [],
        card <- CardComponents.gm_cards(d, evs),
        do: card
  end
end
