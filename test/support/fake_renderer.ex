defmodule AtelierMj.FakeRenderer do
  @moduledoc """
  Rendu simulé : appelle la page d'export dans l'application (vérifie qu'elle
  répond) et produit autant de PNG vides que de pièces attendues (paramètre
  `pages` de la requête simulée, sinon compté d'après la page).
  """
  @behaviour AtelierMj.Orders.Renderer

  def available?, do: true

  @impl true
  def render(url, dir, name) do
    File.mkdir_p!(dir)
    uri = URI.parse(url)
    n = pages(uri)

    pngs =
      for i <- 1..n//1 do
        path = Path.join(dir, "#{name}-#{i}.png")
        File.write!(path, "png")
        path
      end

    {:ok, pngs}
  end

  defp pages(%URI{path: "/export/box"}), do: 1

  defp pages(%URI{path: "/export/maps/" <> _, query: q}) do
    p = URI.decode_query(q)
    max(String.to_integer(p["cols"] || "1"), 1) * max(String.to_integer(p["rows"] || "1"), 1)
  end

  defp pages(%URI{path: "/export/tokens", query: q}),
    do: 2 * length(String.split(URI.decode_query(q)["ids"], ",", trim: true))

  defp pages(%URI{path: "/export/punchouts", query: q}) do
    items =
      for pair <- String.split(URI.decode_query(q)["items"], ",", trim: true) do
        [id, n] = String.split(pair, ":")
        {AtelierMj.Repo.get!(AtelierMj.Tokens.Token, String.to_integer(id)), String.to_integer(n)}
      end

    2 * length(AtelierMj.Orders.Punchout.layout(items))
  end

  defp pages(%URI{path: "/export/cards", query: q}) do
    p = URI.decode_query(q)
    ids = String.split(p["ids"] || "", ",", trim: true)
    gm = String.split(p["gm"] || "", ",", trim: true)
    2 * (length(ids) + length(gm))
  end
end
