defmodule AtelierMj.Repo.Migrations.MinorNpcCards do
  use Ecto.Migration

  # Les PNJ nommés qui reprennent le profil d'un monstre (créés à l'import avec
  # un dos uniforme) deviennent des « PNJ mineurs ».
  def up do
    execute("UPDATE cards SET kind = 'minor_npc' WHERE kind = 'npc' AND plain_back")
  end

  def down do
    execute("UPDATE cards SET kind = 'npc' WHERE kind = 'minor_npc'")
  end
end
