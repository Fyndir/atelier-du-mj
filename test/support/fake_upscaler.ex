defmodule AtelierMj.FakeUpscaler do
  @moduledoc "Agrandissement simulé : une grille quatre fois plus grande."
  @behaviour AtelierMj.Upscaler

  @impl true
  def available?, do: true

  @impl true
  def upscale(src, dest) do
    {:ok, info} = AtelierMj.ImageInfo.read(src)
    AtelierMj.TestPNG.write!(dest, AtelierMj.TestPNG.grid(info.width * 4, info.height * 4, 200))
    :ok
  end
end
