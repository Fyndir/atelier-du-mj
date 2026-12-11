defmodule AtelierMj.Faces do
  @moduledoc """
  Visages d'une illustration (détecteur YuNet d'OpenCV), pour cadrer jetons et
  dos de cartes sur la tête d'un personnage. Les monstres n'en ont pas : le
  cadrage retombe alors sur le sujet (`AtelierMj.Tokens.Framing`).
  """
  require Logger

  @callback detect(path :: Path.t()) :: [map()]

  @doc "Visages (`%{\"x\", \"y\", \"w\", \"h\", \"score\"}`, fractions de l'image) ; [] sinon."
  def detect(path), do: impl().detect(path)

  defp impl, do: Application.get_env(:atelier_mj, :face_detector, __MODULE__.YuNet)

  defmodule YuNet do
    @moduledoc false
    @behaviour AtelierMj.Faces
    require Logger

    defp python, do: System.get_env("FACES_PYTHON", "/opt/faces/venv/bin/python")
    defp model, do: System.get_env("FACES_MODEL", "/opt/faces/yunet.onnx")
    defp script, do: Application.app_dir(:atelier_mj, "priv/vision/faces.py")

    @impl true
    def detect(path) do
      if File.exists?(python()) and File.exists?(model()) do
        case System.cmd(python(), [script(), model(), path], stderr_to_stdout: false) do
          {out, 0} ->
            case Jason.decode(String.trim(out)) do
              {:ok, faces} when is_list(faces) -> faces
              _ -> []
            end

          {_, code} ->
            Logger.warning("Détection des visages en échec (#{code})")
            []
        end
      else
        []
      end
    rescue
      _ -> []
    end
  end
end
