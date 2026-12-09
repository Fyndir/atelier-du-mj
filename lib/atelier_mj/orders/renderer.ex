defmodule AtelierMj.Orders.Renderer do
  @moduledoc """
  Rendu des pièces à imprimer en images PNG à 300 ppp : la page d'export
  (cartes, plans, jetons, boîte), servie par l'application elle-même, est
  imprimée en PDF par Chromium sans interface, puis chaque page est convertie
  par `pdftoppm`. Une page du PDF = une pièce, au pixel près.
  """

  @callback render(url :: String.t(), dir :: Path.t(), name :: String.t()) ::
              {:ok, [Path.t()]} | {:error, term}

  @behaviour __MODULE__

  @browsers ~w(chromium chromium-browser google-chrome chrome-headless-shell headless_shell)

  @doc "Navigateur utilisé (variable CHROMIUM_PATH, sinon le premier trouvé)."
  def browser do
    case System.get_env("CHROMIUM_PATH") do
      path when is_binary(path) and path != "" -> if File.exists?(path), do: path
      _ -> Enum.find_value(@browsers, &System.find_executable/1)
    end
  end

  def available?, do: browser() != nil and System.find_executable("pdftoppm") != nil

  @impl true
  def render(url, dir, name) do
    File.mkdir_p!(dir)
    pdf = Path.join(dir, name <> ".pdf")

    args = [
      "--headless",
      "--no-sandbox",
      "--disable-gpu",
      "--disable-dev-shm-usage",
      "--hide-scrollbars",
      "--user-data-dir=#{Path.join(dir, "chrome-" <> name)}",
      "--no-pdf-header-footer",
      "--print-to-pdf-no-header",
      "--run-all-compositor-stages-before-draw",
      "--virtual-time-budget=30000",
      "--print-to-pdf=#{pdf}",
      url
    ]

    with exe when is_binary(exe) <- browser() || {:error, :no_browser},
         {_, 0} <- System.cmd(exe, args, stderr_to_stdout: true),
         true <- File.exists?(pdf) || {:error, :no_pdf},
         {_, 0} <-
           System.cmd("pdftoppm", ["-r", "300", "-png", pdf, Path.join(dir, name)],
             stderr_to_stdout: true
           ) do
      pngs =
        dir
        |> File.ls!()
        |> Enum.filter(&(String.starts_with?(&1, name <> "-") and String.ends_with?(&1, ".png")))
        |> Enum.sort_by(fn f ->
          [_, n] = Regex.run(~r/-(\d+)\.png$/, f)
          String.to_integer(n)
        end)
        |> Enum.map(&Path.join(dir, &1))

      {:ok, pngs}
    else
      {:error, _} = e ->
        e

      {out, code} when is_integer(code) ->
        {:error, {:render_failed, code, String.slice(out, 0, 300)}}

      other ->
        {:error, other}
    end
  end
end
