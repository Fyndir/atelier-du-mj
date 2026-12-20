defmodule AtelierMj.Cards.AideDD do
  @moduledoc """
  Import d'une fiche AideDD (https://www.aidedd.org) : monstre, sort ou objet.

  Une seule page est lue, à la demande explicite de l'utilisateur ; rien n'est
  mis en cache ni redistribué. Le contenu reste la propriété de ses ayants droit :
  la carte garde l'adresse de la fiche d'origine.
  """
  require Logger

  alias AtelierMj.Cards.Parser

  @hosts ~w(www.aidedd.org aidedd.org)
  @block ~w(address article aside blockquote dd div dl dt figcaption footer form h1 h2 h3 h4 h5 h6 header hr li main ol p pre section table tbody thead tfoot tr ul)
  @skip ~w(script style noscript nav svg button select iframe)

  @doc "Vérifie qu'une adresse est une page AideDD en HTTPS."
  def valid_url?(url) do
    case URI.parse(String.trim(to_string(url))) do
      %URI{scheme: scheme, host: host} when scheme in ["https", "http"] and host in @hosts -> true
      _ -> false
    end
  end

  @doc "Type de carte d'après l'adresse (`nil` si inconnu)."
  def kind_from_url(url) do
    path = URI.parse(url).path || ""

    cond do
      path =~ ~r{/(monster|monstres?|dnd/monstres)}i -> "monster"
      path =~ ~r{/(spell|sorts?|dnd/sorts)}i -> "spell"
      path =~ ~r{/(magic-item|objets?|dnd/om)}i -> "item"
      true -> nil
    end
  end

  @doc """
  Lit la fiche et la transforme en carte. Retourne
  `{:ok, %{kind, name, data, source_url}}` ou `{:error, raison}`.
  """
  def import(url) do
    url = String.trim(url)

    with true <- valid_url?(url) || {:error, :invalid_url},
         {:ok, html} <- fetcher().fetch(url),
         text when text != "" <- html_to_text(html, kind_from_url(url)) || {:error, :empty} do
      parsed = Parser.parse(text, kind_from_url(url))

      cond do
        # Page de vérification anti-robot (« Please wait while your request is
        # being verified… ») : AideDD injoignable, pas une fiche.
        challenge?(text) ->
          {:error, :unavailable}

        parsed.name == "" ->
          {:error, :not_recognized}

        # Une fiche de monstre a au moins sa classe d'armure ou ses points de vie.
        parsed.kind in ["monster", "npc"] and blank?(parsed.data["ac"]) and
            blank?(parsed.data["hp"]) ->
          {:error, :not_recognized}

        true ->
          Logger.info("Fiche AideDD importée : #{parsed.name}", event: :card_imported)
          {:ok, parsed |> Map.put(:source_url, url) |> Map.put(:image_url, image_url(html, url))}
      end
    else
      {:error, reason} = error ->
        Logger.warning("Import AideDD impossible (#{inspect(reason)}) : #{url}",
          event: :card_import_failed
        )

        error

      _ ->
        {:error, :empty}
    end
  end

  defp challenge?(text),
    do:
      text =~
        ~r/request is being verified|checking your browser|just a moment|enable javascript and cookies/iu

  defp blank?(v), do: v in [nil, ""]

  @index_url "https://www.aidedd.org/monster/fr/"
  @index_2014_url "https://www.aidedd.org/monster-dnd5/fr/"
  @page_2014_url "https://www.aidedd.org/dnd/monstres.php?vf="
  @index_ttl_ms 24 * 3600 * 1000

  # Noms des livres de 2014 (traduction française) devenus autre chose en 2024.
  @renamed %{
    "veteran" => "combattant-veteran",
    "ecclesiastique" => "pretre",
    "pretre" => "pretre",
    "acolyte" => "pretre-acolyte",
    "malfrat" => "gros-bras",
    "brute" => "gros-bras",
    "apprenti magicien" => "mage-apprenti",
    "capitaine des gardes" => "garde-capitaine",
    "fanatique de culte" => "cultiste-fanatique",
    "fanatique" => "cultiste-fanatique",
    "adepte de culte" => "cultiste",
    "membre de secte" => "cultiste",
    "fanatique de secte" => "cultiste-fanatique",
    "cultiste" => "cultiste"
  }

  # Peuple ou origine ajoutés au nom d'un profil générique (« noble halfelin »).
  @qualifiers ~w(humain humaine elfe elfes nain naine halfelin halfeline gnome demi orc
                 drakeide tieffelin goliath aasimar)
  @stopwords ~w(de du des la le les l d un une)

  @doc """
  Cherche la version 2024 d'un monstre sur AideDD (Manuel des monstres 2024)
  par son nom français, même écrit à la mode 2014 : « capitaine bandit »
  trouve « Bandit, capitaine », « vétéran » trouve « Combattant, vétéran »,
  « gardes » trouve « Garde », « noble halfelin » trouve « Noble ».
  Le nom est d'abord cherché dans l'index des monstres 2024 (lu une fois par
  jour) : seules les fiches qui existent sont ouvertes.
  Retourne `{:ok, carte}` ou `{:error, :not_found}`.
  """
  def lookup_monster(name) do
    case index() do
      {:ok, index} ->
        case find_2024(name, index) do
          nil -> {:error, :not_found}
          slug -> fetch_monster(slug)
        end

      # Index illisible : on essaie directement les adresses probables.
      {:error, _} ->
        name
        |> slug_candidates()
        |> Enum.reduce_while({:error, :not_found}, fn slug, acc ->
          case fetch_monster(slug) do
            {:error, :not_found} -> {:cont, acc}
            other -> {:halt, other}
          end
        end)
    end
  end

  defp fetch_monster(slug) do
    case __MODULE__.import(@index_url <> slug) do
      {:error, :not_recognized} -> {:error, :not_found}
      other -> other
    end
  end

  @doc false
  def find_2024(name, index) do
    by_tokens = Map.new(index, fn {_name, slug} -> {tokens(slug), slug} end)
    slugs = MapSet.new(index, &elem(&1, 1))
    words = name |> slugify() |> String.split("-", trim: true)

    variants =
      [
        words,
        singular(words),
        Enum.reject(words, &(&1 in @qualifiers)),
        words |> singular() |> Enum.reject(&(&1 in @qualifiers)),
        # Objets animés renommés en 2024 : « Épée volante » → « Épée volante animée ».
        singular_all(words),
        singular_all(words) ++ ["animee"],
        singular_all(words) ++ ["anime"]
      ]
      |> Enum.uniq()
      |> Enum.reject(&(&1 == []))

    Enum.find_value(variants, fn ws ->
      key = Enum.join(ws, " ")
      renamed = Map.get(@renamed, key)

      cond do
        renamed && MapSet.member?(slugs, renamed) -> renamed
        slug = by_tokens[tokens(Enum.join(ws, "-"))] -> slug
        true -> nil
      end
    end)
  end

  defp tokens(slug),
    do: slug |> String.split("-", trim: true) |> Enum.reject(&(&1 in @stopwords)) |> Enum.sort()

  # Pluriel retiré du premier mot (« nuées de rats » → « nuée de rats »).
  defp singular([first | rest]), do: [unplural(first) | rest]

  # Pluriel retiré de chaque mot (« épées volantes » → « épée volante »).
  defp singular_all(words), do: Enum.map(words, &unplural/1)

  # « tribaux » → « tribal », « épées » → « épée ».
  defp unplural(word) do
    if word =~ ~r/(?<=.{2})aux$/,
      do: String.replace(word, ~r/aux$/, "al"),
      else: String.replace(word, ~r/(?<=.{3})[sx]$/, "")
  end

  @item_index_url "https://www.aidedd.org/magic-item/fr/"

  @doc "Index des objets magiques 2024 : `[{nom, slug}]` (mis en cache un jour)."
  def item_index, do: index(@item_index_url)

  @doc """
  Fiche 2024 d'un objet magique sur AideDD, par son nom exact dans l'index
  (« Armure de mithral »). Retourne `{:ok, carte}` ou `{:error, raison}`.
  """
  def lookup_item(name) do
    key = slugify(name)

    with {:ok, index} <- item_index(),
         {_, slug} <-
           Enum.find(index, fn {n, _} -> slugify(n) == key end) || {:error, :not_found} do
      case __MODULE__.import(@item_index_url <> slug) do
        {:error, :not_recognized} -> {:error, :not_found}
        other -> other
      end
    end
  end

  @doc """
  Fiche 2014 d'un monstre sur AideDD, quand il n'a ni version 2024 ni fiche
  dans le livre (« guerrier tribaux » → Guerrier tribal, « reine lézard » →
  Roi/reine lézard). Retourne `{:ok, carte}` ou `{:error, :not_found}`.
  """
  def lookup_monster_2014(name) do
    with {:ok, index} <- index(@index_2014_url),
         slug when is_binary(slug) <- find_2014_monster(name, index) || {:error, :not_found} do
      case __MODULE__.import(@page_2014_url <> slug) do
        {:error, :not_recognized} -> {:error, :not_found}
        other -> other
      end
    end
  end

  @doc false
  def find_2014_monster(name, index) do
    # « Roi/reine lézard » : lui-même (son nom AideDD, repris par l'import),
    # « Roi lézard » et « Reine lézard ».
    entries =
      Enum.flat_map(index, fn {entry, slug} ->
        case String.split(entry, "/", parts: 2) do
          [left, right] ->
            [_ | rest] = String.split(right)
            [{entry, slug}, {Enum.join([left | rest], " "), slug}, {right, slug}]

          _ ->
            [{entry, slug}]
        end
      end)

    by_tokens = Map.new(entries, fn {entry, slug} -> {tokens(slugify(entry)), slug} end)
    words = name |> slugify() |> String.split("-", trim: true)

    [words, singular(words), singular_all(words)]
    |> Enum.uniq()
    |> Enum.find_value(&by_tokens[tokens(Enum.join(&1, "-"))])
  end

  @doc "Index des monstres 2024 : `[{nom, slug}]` (mis en cache un jour)."
  def index, do: index(@index_url)

  @doc "Index des monstres 2014 : `[{nom, slug}]` (mis en cache un jour)."
  def index_2014, do: index(@index_2014_url)

  defp index(url) do
    now = System.monotonic_time(:millisecond)

    case :persistent_term.get({__MODULE__, :index, url}, nil) do
      {at, list} when now - at < @index_ttl_ms ->
        {:ok, list}

      _ ->
        with {:ok, html} <- fetcher().fetch(url),
             {:ok, doc} <- Floki.parse_document(html),
             list when list != [] <- index_links(doc) do
          :persistent_term.put({__MODULE__, :index, url}, {now, list})
          {:ok, list}
        else
          {:error, reason} -> {:error, reason}
          _ -> {:error, :empty_index}
        end
    end
  end

  @doc """
  Illustration d'un monstre dans les fiches 2014 d'AideDD, quand la version
  2024 n'existe pas ou n'a pas d'image. Le nom est cherché dans l'index 2014
  (lu une fois par jour) ; une variante du livre (« Troglodyte brutal »,
  « Jeune cerbère ») prend à défaut l'image de la créature de base.
  Retourne `{:ok, adresse_image}` ou `{:error, raison}`.
  """
  def image_2014(name) do
    with {:ok, index} <- index(@index_2014_url),
         slug when is_binary(slug) <- find_2014(name, index) || {:error, :not_found},
         page = @page_2014_url <> slug,
         {:ok, html} <- fetcher().fetch(page),
         url when is_binary(url) <- image_url(html, page) || {:error, :no_image} do
      {:ok, url}
    end
  end

  @doc false
  def find_2014(name, index) do
    words = name |> slugify() |> String.split("-", trim: true)

    # Le nom entier, puis sans son premier ou son dernier mot (variante).
    shorter =
      if length(words) > 1,
        do: [Enum.drop(words, -1), tl(words)],
        else: []

    [words | shorter]
    |> Enum.reject(fn ws -> Enum.all?(ws, &(&1 in @stopwords)) end)
    |> Enum.find_value(fn ws -> find_2024(Enum.join(ws, " "), index) end)
  end

  @doc false
  def reset_index do
    for url <- [@index_url, @index_2014_url, @item_index_url],
        do: :persistent_term.erase({__MODULE__, :index, url})

    :ok
  end

  defp index_links(doc) do
    doc
    |> Floki.find("a[href]")
    |> Enum.flat_map(fn a ->
      href = a |> Floki.attribute("href") |> List.first("")

      case Regex.run(
             ~r{(?:^|/monster/fr/|/magic-item/fr/|monstres\.php\?vf=)([a-z0-9-]+)/?$},
             href
           ) do
        [_, slug] when href != "" ->
          if String.contains?(href, ["/monster/fr/", "/magic-item/fr/", "vf="]) or
               not String.contains?(href, "/"),
             do: [{String.trim(Floki.text(a)), slug}],
             else: []

        _ ->
          []
      end
    end)
    |> Enum.reject(fn {name, _} -> name == "" end)
    |> Enum.uniq_by(&elem(&1, 1))
  end

  @doc "Adresse AideDD (slug) d'un nom : minuscules, sans accents, tirets."
  def slugify(name) do
    name
    |> to_string()
    |> String.downcase()
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
  end

  defp slug_candidates(name) do
    base = slugify(name)
    words = String.split(base, "-")
    reversed = words |> Enum.reverse() |> Enum.join("-")
    Enum.uniq([base, Enum.join(singular(words), "-"), reversed] |> Enum.reject(&(&1 == "")))
  end

  defp fetcher, do: Application.get_env(:atelier_mj, :aidedd_fetcher, __MODULE__.HTTP)

  @doc """
  Convertit une page HTML en texte ligne par ligne, à partir du titre (h1)
  de la fiche. Les blocs (div, p, titres, lignes de tableau…) deviennent des
  retours à la ligne.
  """
  def html_to_text(html, kind \\ nil) do
    with {:ok, doc} <- Floki.parse_document(html) do
      # Présentation d'un monstre (fiches 2014), sous son bloc de stats : elle
      # serait lue comme la suite de sa dernière attaque.
      doc = if kind == "monster", do: Floki.filter_out(doc, "div.description"), else: doc
      title = doc |> Floki.find("h1") |> List.first()
      title_text = if title, do: title |> Floki.text() |> String.trim(), else: nil

      lines =
        doc
        |> Floki.find("body")
        |> case do
          [] -> doc
          body -> body
        end
        |> render([])
        |> IO.iodata_to_binary()
        |> String.split("\n")
        |> Enum.map(&(&1 |> String.replace(~r/\s+/u, " ") |> String.trim()))
        |> Enum.reject(&(&1 == ""))

      lines =
        case title_text && Enum.find_index(lines, &(&1 == title_text)) do
          nil -> lines
          i -> Enum.drop(lines, i)
        end

      Enum.join(lines, "\n")
    else
      _ -> ""
    end
  end

  defp render(nodes, acc) when is_list(nodes), do: Enum.reduce(nodes, acc, &render/2)
  defp render(text, acc) when is_binary(text), do: [acc, text]
  defp render({:comment, _}, acc), do: acc
  defp render({:pi, _, _}, acc), do: acc
  defp render({:doctype, _, _, _}, acc), do: acc
  defp render({tag, _attrs, _children}, acc) when tag in @skip, do: acc
  defp render({"br", _, _}, acc), do: [acc, "\n"]

  defp render({tag, _, children}, acc) when tag in ["td", "th"],
    do: [render(children, [acc, " "]), " "]

  defp render({tag, _, children}, acc) when tag in @block,
    do: [render(children, [acc, "\n"]), "\n"]

  defp render({_tag, _, children}, acc), do: render(children, acc)
  defp render(_, acc), do: acc

  @doc """
  Illustration de la fiche (`<img src='img/mimic.jpg' …>`), en adresse absolue.
  Les pages déclarent `<base href='../'>` : l'image est sous `/monster/img/`.
  """
  def image_url(html, page_url) do
    base =
      case Regex.run(~r{<base[^>]+href=['"]([^'"]+)['"]}iu, html) do
        [_, href] -> page_url |> URI.merge(href) |> to_string()
        _ -> page_url
      end

    case Regex.run(
           ~r{<img[^>]+src=['"]([^'"]*(?:img|images)/[^'"]+\.(?:jpe?g|png|webp))['"]}iu,
           html
         ) do
      [_, src] -> base |> URI.merge(src) |> to_string()
      _ -> nil
    end
  end

  @doc "Télécharge l'illustration d'une fiche dans un fichier temporaire."
  def download_image(url) do
    with {:ok, body} <- AtelierMj.HTTP.get(url, accept: "image/*", max_bytes: 5_000_000) do
      path = Path.join(System.tmp_dir!(), "aidedd-#{System.unique_integer([:positive])}")
      File.write!(path, body)
      {:ok, path}
    end
  end

  defmodule HTTP do
    @moduledoc "Lecture d'une page AideDD."
    def fetch(url), do: AtelierMj.HTTP.get(url, accept: "text/html", max_bytes: 3_000_000)
  end
end
