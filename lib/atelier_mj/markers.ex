defmodule AtelierMj.Markers do
  @moduledoc """
  Marqueurs numérotés lus sur un plan (disques blancs « 1 », « 2 »…), pour
  rattacher chaque point d'intérêt au plan qui porte son numéro et l'y poser.
  """

  @callback detect(path :: Path.t()) :: [map()]

  @doc "Marqueurs `%{\"n\", \"x\", \"y\"}` (x, y en fractions) ; [] sans détecteur."
  def detect(path), do: impl().detect(path)

  defp impl, do: Application.get_env(:atelier_mj, :marker_detector, __MODULE__.OpenCV)

  defmodule OpenCV do
    @moduledoc false
    @behaviour AtelierMj.Markers
    require Logger

    defp python, do: System.get_env("FACES_PYTHON", "/opt/faces/venv/bin/python")
    defp script, do: Application.app_dir(:atelier_mj, "priv/vision/markers.py")

    @impl true
    def detect(path) do
      with true <- File.exists?(python()),
           exe when is_binary(exe) <- System.find_executable("tesseract"),
           # Un fil par tesseract : les plans sont lus en parallèle (sinon les
           # fils se marchent dessus et la lecture dépasse le délai).
           {out, 0} <- System.cmd(python(), [script(), path], env: [{"OMP_THREAD_LIMIT", "1"}]),
           {:ok, list} when is_list(list) <- Jason.decode(String.trim(out)) do
        for %{"n" => n, "x" => x, "y" => y} <- list, do: %{"n" => n, "x" => x, "y" => y}
      else
        {_, code} when is_integer(code) ->
          Logger.warning("Lecture des marqueurs en échec (#{code})")
          []

        _ ->
          []
      end
    rescue
      _ -> []
    end
  end
end
