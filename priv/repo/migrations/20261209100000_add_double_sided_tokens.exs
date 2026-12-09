defmodule AtelierMj.Repo.Migrations.AddDoubleSidedTokens do
  use Ecto.Migration

  def change do
    # Image de verso facultative ; sans elle le verso reprend le recto.
    alter table(:tokens) do
      add :back_image_path, :string
      add :back_content_type, :string
    end

    # "duplex" : recto verso par l'imprimante ; "fold" : jeton à plier.
    alter table(:token_sheets) do
      add :double_sided_mode, :string, null: false, default: "duplex"
    end
  end
end
