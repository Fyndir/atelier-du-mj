defmodule AtelierMj.FakeMarkers do
  @moduledoc "Pas de lecture des plans en test : aucun marqueur."
  @behaviour AtelierMj.Markers

  @impl true
  def detect(_path), do: []
end
