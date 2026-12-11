defmodule AtelierMj.FakeFaces do
  @moduledoc "Pas de détecteur en test : aucun visage (cadrage par le sujet)."
  @behaviour AtelierMj.Faces

  @impl true
  def detect(_path), do: []
end
