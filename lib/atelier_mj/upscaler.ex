defmodule AtelierMj.Upscaler do
  @moduledoc """
  Agrandissement ×4 d'une image par IA (Real-ESRGAN, modèle
  « realesr-animevideov3 », adapté aux illustrations). Tourne sur le processeur
  via Vulkan (llvmpipe) : quelques minutes pour un plan pleine page.
  """
  require Logger

  @callback available?() :: boolean()
  @callback upscale(src :: Path.t(), dest :: Path.t()) :: :ok | {:error, term()}

  @scale 4
  def scale, do: @scale

  @doc "Plus grand côté accepté (au-delà, l'image est déjà assez fine et le calcul trop long)."
  def max_side, do: 2_500

  def impl, do: Application.get_env(:atelier_mj, :upscaler, __MODULE__.RealEsrgan)
  def available?, do: impl().available?()
  def upscale(src, dest), do: impl().upscale(src, dest)

  defmodule RealEsrgan do
    @moduledoc false
    @behaviour AtelierMj.Upscaler

    defp exe,
      do: System.get_env("REALESRGAN_BIN") || System.find_executable("realesrgan-ncnn-vulkan")

    defp models, do: System.get_env("REALESRGAN_MODELS", "/opt/realesrgan/models")

    @impl true
    def available?, do: is_binary(exe()) and File.dir?(models())

    @impl true
    def upscale(src, dest) do
      args =
        ["-i", src, "-o", dest, "-n", "realesr-animevideov3", "-s", "4", "-m", models()] ++
          ["-f", dest |> Path.extname() |> String.trim_leading(".")]

      case System.cmd(exe(), args, stderr_to_stdout: true) do
        {_, 0} ->
          if File.exists?(dest), do: :ok, else: {:error, :no_output}

        {out, code} ->
          Logger.error("Real-ESRGAN a échoué (#{code}) : #{String.slice(out, -500, 500)}",
            event: :upscale_failed
          )

          {:error, :failed}
      end
    end
  end
end
