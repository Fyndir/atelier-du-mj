defmodule AtelierMj.FakeAideDD do
  @moduledoc "Remplace l'accès réseau à AideDD dans les tests."
  alias AtelierMj.Fixtures.StatBlocks

  def fetch("https://www.aidedd.org/monster/fr/rodeur-des-tourbieres"),
    do: {:ok, StatBlocks.monster_html()}

  def fetch("https://www.aidedd.org/monster/fr/vide"),
    do: {:ok, "<html><body><p>Rien</p></body></html>"}

  def fetch(_url), do: {:error, :not_found}
end
