defmodule AtelierMj.Grid do
  @moduledoc """
  Grille dessinée sur un plan, détectée sur le serveur (OpenCV) pour calibrer
  les plans dès l'import. Prudent : nil si la grille ne ressort pas nettement
  (traits pâles, grille inclinée, plan sans cases), le plan reste à calibrer.
  """

  @callback detect(path :: Path.t()) :: map() | nil

  @doc "Attributs de calibrage (`Maps.calibrate/2`) du plan, ou nil."
  def detect(path), do: impl().detect(path)

  defp impl, do: Application.get_env(:atelier_mj, :grid_detector, __MODULE__.OpenCV)

  defmodule OpenCV do
    @moduledoc false
    @behaviour AtelierMj.Grid
    require Logger

    defp python, do: System.get_env("FACES_PYTHON", "/opt/faces/venv/bin/python")
    defp script, do: Application.app_dir(:atelier_mj, "priv/vision/grid.py")

    @impl true
    def detect(path) do
      with true <- File.exists?(python()),
           {out, 0} <- System.cmd(python(), [script(), path]),
           {:ok, %{"cw" => cw, "ch" => ch, "ox" => ox, "oy" => oy}} <-
             Jason.decode(String.trim(out)) do
        %{
          cell_w_px: cw,
          cell_h_px: ch,
          offset_x: ox,
          offset_y: oy,
          calibration_source: "auto"
        }
      else
        {_, code} when is_integer(code) ->
          Logger.warning("Détection de la grille en échec (#{code})")
          nil

        _ ->
          nil
      end
    rescue
      _ -> nil
    end
  end
end
