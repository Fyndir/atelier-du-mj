defmodule AtelierMj.Cards.ImageSearch do
  @moduledoc """
  Recherche d'illustrations sous licence libre (Creative Commons, domaine public)
  via l'API Openverse (https://openverse.org), qui indexe notamment Wikimedia
  Commons et Flickr. Chaque résultat garde son auteur, sa licence et sa page
  d'origine pour le crédit.
  """
  require Logger

  @api "https://api.openverse.org/v1/images/"

  defmodule Result do
    @moduledoc false
    defstruct [
      :id,
      :title,
      :thumbnail,
      :url,
      :creator,
      :license,
      :license_url,
      :landing_url,
      :source,
      :width,
      :height
    ]
  end

  @doc "Cherche des images pour `query`. Retourne `{:ok, [Result]}` ou `{:error, raison}`."
  def search(query) do
    query = query |> to_string() |> String.trim() |> String.slice(0, 120)

    if query == "" do
      {:ok, []}
    else
      params = URI.encode_query(%{q: query, page_size: 20, mature: false})

      with {:ok, body} <- client().get_json(@api <> "?" <> params),
           {:ok, %{"results" => results}} when is_list(results) <- Jason.decode(body) do
        {:ok, results |> Enum.map(&to_result/1) |> Enum.reject(&is_nil/1)}
      else
        {:error, reason} ->
          Logger.warning("Recherche d'images impossible : #{inspect(reason)}",
            event: :image_search_failed
          )

          {:error, reason}

        _ ->
          {:error, :bad_response}
      end
    end
  end

  @doc "Télécharge l'image choisie dans un fichier temporaire."
  def download(%Result{url: url}) do
    with {:ok, body} <- client().get_image(url) do
      path = Path.join(System.tmp_dir!(), "illustration-#{System.unique_integer([:positive])}")
      File.write!(path, body)
      {:ok, path}
    end
  end

  @doc "Texte de crédit : « Titre — Auteur — CC BY 2.0 (source) »."
  def credit(%Result{} = r) do
    [r.title, r.creator && "par #{r.creator}", license_label(r.license), r.source]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
    |> String.slice(0, 480)
  end

  def license_label(nil), do: nil
  def license_label("cc0"), do: "CC0"
  def license_label("pdm"), do: "Domaine public"
  def license_label(l), do: "CC " <> String.upcase(l)

  defp to_result(%{"url" => url} = r) when is_binary(url) do
    %Result{
      id: to_string(r["id"]),
      title: r["title"],
      thumbnail: r["thumbnail"] || url,
      url: url,
      creator: r["creator"],
      license:
        case {r["license"], r["license_version"]} do
          {l, v} when is_binary(l) and is_binary(v) and l not in ["cc0", "pdm"] -> "#{l} #{v}"
          {l, _} -> l
        end,
      license_url: r["license_url"],
      landing_url: r["foreign_landing_url"],
      source: r["source"],
      width: r["width"],
      height: r["height"]
    }
  end

  defp to_result(_), do: nil

  defp client, do: Application.get_env(:atelier_mj, :image_search_client, __MODULE__.Client)

  defmodule Client do
    @moduledoc false
    def get_json(url),
      do: AtelierMj.HTTP.get(url, accept: "application/json", max_bytes: 2_000_000)

    def get_image(url),
      do: AtelierMj.HTTP.get(url, accept: "image/*", max_bytes: 15_000_000, timeout: 30_000)
  end
end
