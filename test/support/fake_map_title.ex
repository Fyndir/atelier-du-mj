defmodule AtelierMj.FakeMapTitle do
  @moduledoc "Pas de lecture des titres de cartes en test."
  @behaviour AtelierMj.MapTitle

  @impl true
  def words(_path, _width), do: []
end
