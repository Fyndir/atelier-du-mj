defmodule AtelierMj.FakeMarkers do
  @moduledoc "Pas de lecture des plans en test : aucun marqueur."
  @behaviour AtelierMj.Markers

  @impl true
  def detect(_path), do: []
end

defmodule AtelierMj.FakeGrid do
  @moduledoc "Pas de détection de grille en test, sauf réglage `:fake_grid`."
  @behaviour AtelierMj.Grid

  @impl true
  def detect(_path), do: Application.get_env(:atelier_mj, :fake_grid)
end

defmodule AtelierMj.FakeCaptions do
  @moduledoc "Pas de seconde lecture des légendes en test."
  @behaviour AtelierMj.Captions

  @impl true
  def read(_paths), do: %{}
end
