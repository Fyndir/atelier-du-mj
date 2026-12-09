defmodule AtelierMj.Tokens do
  @moduledoc "Jetons et planches de jetons d'un utilisateur."
  import Ecto.Query
  require Logger

  alias AtelierMj.{Repo, Storage}
  alias AtelierMj.Tokens.{Sheet, Token}
  alias AtelierMj.Printing.SheetLayout

  # --- Jetons -----------------------------------------------------------------

  def list_tokens(user) do
    Repo.all(from t in Token, where: t.user_id == ^user.id, order_by: [asc: t.name, asc: t.id])
  end

  def get_token(user, id), do: Repo.get_by(Token, id: id, user_id: user.id)

  def create_token_from_upload(user, tmp_path, original_name, attrs \\ %{}) do
    with {:ok, rel, info} <- Storage.store_image(tmp_path, user.id, :tokens) do
      attrs =
        Map.merge(
          %{"name" => default_name(original_name)},
          Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
        )
        |> Map.merge(%{"image_path" => rel, "content_type" => info.content_type})

      case %Token{user_id: user.id} |> Token.create_changeset(attrs) |> Repo.insert() do
        {:ok, token} ->
          Logger.info("Jeton importé « #{token.name} »",
            event: :token_uploaded,
            token_id: token.id
          )

          {:ok, token}

        error ->
          Storage.delete(rel)
          error
      end
    end
  end

  def change_token(token, attrs \\ %{}), do: Token.changeset(token, attrs)

  def update_token(token, attrs), do: token |> Token.changeset(attrs) |> Repo.update()

  @doc "Ajoute ou remplace l'image de verso d'un jeton."
  def set_back_image(%Token{} = token, tmp_path) do
    with {:ok, rel, info} <- Storage.store_image(tmp_path, token.user_id, :tokens),
         {:ok, updated} <-
           token
           |> Token.back_changeset(%{back_image_path: rel, back_content_type: info.content_type})
           |> Repo.update() do
      if token.back_image_path, do: Storage.delete(token.back_image_path)

      Logger.info("Verso ajouté au jeton « #{token.name} »",
        event: :token_back_set,
        token_id: token.id
      )

      {:ok, updated}
    end
  end

  def remove_back_image(%Token{back_image_path: nil} = token), do: {:ok, token}

  def remove_back_image(%Token{} = token) do
    with {:ok, updated} <-
           token
           |> Token.back_changeset(%{back_image_path: nil, back_content_type: nil})
           |> Repo.update() do
      Storage.delete(token.back_image_path)
      {:ok, updated}
    end
  end

  def delete_token(%Token{} = token) do
    with {:ok, token} <- Repo.delete(token) do
      Storage.delete(token.image_path)
      if token.back_image_path, do: Storage.delete(token.back_image_path)
      Logger.info("Jeton supprimé « #{token.name} »", event: :token_deleted, token_id: token.id)
      {:ok, token}
    end
  end

  # --- Planches ---------------------------------------------------------------

  def list_sheets(user) do
    Repo.all(
      from s in Sheet, where: s.user_id == ^user.id, order_by: [desc: s.updated_at, desc: s.id]
    )
  end

  def get_sheet(user, id), do: Repo.get_by(Sheet, id: id, user_id: user.id)

  def change_sheet(sheet, attrs \\ %{}), do: Sheet.changeset(sheet, attrs)

  def create_sheet(user, attrs) do
    with {:ok, sheet} <- %Sheet{user_id: user.id} |> Sheet.changeset(attrs) |> Repo.insert() do
      Logger.info("Planche créée « #{sheet.name} »", event: :sheet_created, sheet_id: sheet.id)
      {:ok, sheet}
    end
  end

  def update_sheet(sheet, attrs), do: sheet |> Sheet.changeset(attrs) |> Repo.update()

  @doc """
  Modifie la ligne d'un jeton sur la planche. `changes` peut contenir
  `:quantity` (0 retire le jeton) et `:double_sided`.
  """
  def set_item(%Sheet{} = sheet, token_id, changes) do
    current =
      Enum.find(sheet.items, &(&1.token_id == token_id)) ||
        %Sheet.Item{token_id: token_id, quantity: 0, double_sided: false}

    updated = %{
      token_id: token_id,
      quantity: max(Map.get(changes, :quantity, current.quantity), 0),
      double_sided: Map.get(changes, :double_sided, current.double_sided)
    }

    # Cocher recto verso sur un jeton absent l'ajoute en un exemplaire.
    updated =
      if changes[:double_sided] == true and updated.quantity == 0,
        do: %{updated | quantity: 1},
        else: updated

    items =
      sheet.items
      |> Enum.reject(&(&1.token_id == token_id))
      |> Enum.map(&Map.take(&1, [:token_id, :quantity, :double_sided]))
      |> Kernel.++([updated])
      |> Enum.sort_by(& &1.token_id)

    sheet |> Sheet.items_changeset(items) |> Repo.update()
  end

  @doc "Fixe la quantité d'un jeton sur la planche (0 le retire)."
  def set_quantity(%Sheet{} = sheet, token_id, quantity),
    do: set_item(sheet, token_id, %{quantity: quantity})

  def delete_sheet(%Sheet{} = sheet), do: Repo.delete(sheet)

  @doc """
  Jetons de la planche : `{jeton, quantité, recto_verso?}` (les jetons
  supprimés sont ignorés).
  """
  def sheet_entries(user, %Sheet{} = sheet) do
    tokens = user |> list_tokens() |> Map.new(&{&1.id, &1})

    Enum.flat_map(sheet.items, fn %{token_id: id, quantity: q} = item ->
      case tokens[id] do
        nil -> []
        _token when q <= 0 -> []
        token -> [{token, q, item.double_sided == true}]
      end
    end)
  end

  def sheet_layout(user, %Sheet{} = sheet) do
    user
    |> sheet_entries(sheet)
    |> SheetLayout.layout(
      sheet.paper,
      sheet.orientation,
      sheet.margin_in,
      sheet.gap_in,
      sheet.double_sided_mode
    )
  end

  defp default_name(nil), do: "Jeton"

  defp default_name(name) do
    case name |> Path.rootname() |> String.trim() do
      "" -> "Jeton"
      n -> String.slice(n, 0, 120)
    end
  end
end
