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

  def delete_token(%Token{} = token) do
    with {:ok, token} <- Repo.delete(token) do
      Storage.delete(token.image_path)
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

  @doc "Fixe la quantité d'un jeton sur la planche (0 le retire)."
  def set_quantity(%Sheet{} = sheet, token_id, quantity) do
    items =
      sheet.items
      |> Map.new(&{&1.token_id, &1.quantity})
      |> Map.put(token_id, max(quantity, 0))
      |> Enum.sort()

    sheet |> Sheet.items_changeset(items) |> Repo.update()
  end

  def delete_sheet(%Sheet{} = sheet), do: Repo.delete(sheet)

  @doc "Jetons de la planche avec leur quantité (les jetons supprimés sont ignorés)."
  def sheet_entries(user, %Sheet{} = sheet) do
    tokens = user |> list_tokens() |> Map.new(&{&1.id, &1})

    Enum.flat_map(sheet.items, fn %{token_id: id, quantity: q} ->
      case tokens[id] do
        nil -> []
        _token when q <= 0 -> []
        token -> [{token, q}]
      end
    end)
  end

  def sheet_layout(user, %Sheet{} = sheet) do
    user
    |> sheet_entries(sheet)
    |> SheetLayout.layout(sheet.paper, sheet.orientation, sheet.margin_in, sheet.gap_in)
  end

  defp default_name(nil), do: "Jeton"

  defp default_name(name) do
    case name |> Path.rootname() |> String.trim() do
      "" -> "Jeton"
      n -> String.slice(n, 0, 120)
    end
  end
end
