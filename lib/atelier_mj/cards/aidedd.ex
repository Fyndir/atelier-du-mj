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
         text when text != "" <- html_to_text(html) || {:error, :empty} do
      parsed = Parser.parse(text, kind_from_url(url))

      if parsed.name == "" do
        {:error, :not_recognized}
      else
        Logger.info("Fiche AideDD importée : #{parsed.name}", event: :card_imported)
        {:ok, Map.put(parsed, :source_url, url)}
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

  @doc """
  Cherche un monstre sur AideDD par son nom français (« Nuée de rats »,
  « squelettes »…). Essaie le nom puis ses variantes au singulier.
  Retourne `{:ok, carte}` ou `{:error, :not_found}`.
  """
  def lookup_monster(name) do
    name
    |> slug_candidates()
    |> Enum.reduce_while({:error, :not_found}, fn slug, acc ->
      case __MODULE__.import("https://www.aidedd.org/monster/fr/" <> slug) do
        {:ok, parsed} -> {:halt, {:ok, parsed}}
        {:error, :not_found} -> {:cont, acc}
        {:error, :not_recognized} -> {:cont, acc}
        {:error, other} -> {:halt, {:error, other}}
      end
    end)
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

    singular =
      case words do
        [first | rest] -> Enum.join([String.replace(first, ~r/(?<=.{3})[sx]$/, "") | rest], "-")
      end

    Enum.uniq([base, singular] |> Enum.reject(&(&1 == "")))
  end

  defp fetcher, do: Application.get_env(:atelier_mj, :aidedd_fetcher, __MODULE__.HTTP)

  @doc """
  Convertit une page HTML en texte ligne par ligne, à partir du titre (h1)
  de la fiche. Les blocs (div, p, titres, lignes de tableau…) deviennent des
  retours à la ligne.
  """
  def html_to_text(html) do
    with {:ok, doc} <- Floki.parse_document(html) do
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

  defmodule HTTP do
    @moduledoc "Lecture d'une page AideDD."
    def fetch(url), do: AtelierMj.HTTP.get(url, accept: "text/html", max_bytes: 3_000_000)
  end
end
