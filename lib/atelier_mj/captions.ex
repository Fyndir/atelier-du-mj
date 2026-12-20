defmodule AtelierMj.Captions do
  @moduledoc """
  Seconde lecture des illustrations, une par une : leur légende manuscrite
  (« Graxis le Minotaure »), posée sur le dessin, échappe souvent à l'OCR des
  pages. Les lectures sont brutes : `Campaigns.Analyzer` y cherche les noms.
  """

  @callback read(paths :: [Path.t()]) :: %{Path.t() => [String.t()]}

  @doc "Textes lus sur chaque image ; %{} sans lecteur."
  def read([]), do: %{}
  def read(paths), do: impl().read(paths)

  defp impl, do: Application.get_env(:atelier_mj, :caption_reader, __MODULE__.Tesseract)

  defmodule Tesseract do
    @moduledoc false
    @behaviour AtelierMj.Captions
    require Logger

    # Quelques dizaines d'images par lecture : la ligne de commande reste courte.
    @batch 40

    defp python, do: System.get_env("FACES_PYTHON", "/opt/faces/venv/bin/python")
    defp script, do: Application.app_dir(:atelier_mj, "priv/vision/captions.py")

    @impl true
    def read(paths) do
      if File.exists?(python()) and System.find_executable("tesseract") != nil do
        paths |> Enum.chunk_every(@batch) |> Enum.reduce(%{}, &Map.merge(&2, batch(&1)))
      else
        %{}
      end
    end

    defp batch(paths) do
      case System.cmd(python(), [script() | paths]) do
        {out, 0} ->
          for line <- String.split(out, "\n", trim: true),
              {:ok, %{"path" => path, "texts" => texts}} <- [Jason.decode(line)],
              into: %{},
              do: {path, texts}

        {_, code} ->
          Logger.warning("Lecture des légendes en échec (#{code})")
          %{}
      end
    rescue
      _ -> %{}
    end
  end
end
