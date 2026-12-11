defmodule AtelierMj.MapTitle do
  @moduledoc """
  Grands mots gravés sur une carte (son titre : « Les Terres centrales »), lus
  par Tesseract. Les polices décoratives sont lues en morceaux (« HYLE »,
  « L’Apoc »… « LYPSE ») ; l'analyse les complète avec le vocabulaire du livre.
  """

  @callback words(path :: Path.t(), width :: pos_integer()) :: [map()]

  @doc "Mots `%{\"text\", \"x\", \"y\", \"h\"}` (pixels), les plus grands de la carte."
  def words(path, width), do: impl().words(path, width)

  defp impl, do: Application.get_env(:atelier_mj, :map_title_reader, __MODULE__.Tesseract)

  defmodule Tesseract do
    @moduledoc false
    @behaviour AtelierMj.MapTitle

    @impl true
    def words(path, width) do
      with exe when is_binary(exe) <- System.find_executable("tesseract"),
           {out, 0} <-
             System.cmd(exe, [path, "stdout", "-l", "fra", "--psm", "11", "tsv"],
               stderr_to_stdout: false
             ) do
        out
        |> String.split("\n", trim: true)
        |> Enum.drop(1)
        |> Enum.map(&String.split(&1, "\t"))
        |> Enum.flat_map(fn
          [_, _, _, _, _, _, x, y, _w, h, conf, text] ->
            with {conf, _} <- Float.parse(conf),
                 {h, ""} <- Integer.parse(h),
                 true <- conf >= 40 and h >= 0.025 * width and String.length(text) >= 3 do
              [
                %{
                  "text" => text,
                  "x" => String.to_integer(x),
                  "y" => String.to_integer(y),
                  "h" => h
                }
              ]
            else
              _ -> []
            end

          _ ->
            []
        end)
      else
        _ -> []
      end
    rescue
      _ -> []
    end
  end
end
