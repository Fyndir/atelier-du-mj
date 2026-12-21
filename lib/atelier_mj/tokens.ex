defmodule AtelierMj.Tokens do
  @moduledoc "Jetons et planches de jetons d'un utilisateur."
  import Ecto.Query
  require Logger

  alias AtelierMj.{Repo, Storage}
  alias AtelierMj.Tokens.{Framing, Sheet, Token}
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

  @doc "Cadrage choisi à la main (`%{\"x\", \"y\", \"w\", \"h\"}`, fractions de l'image)."
  def set_crop(%Token{} = token, crop),
    do: token |> Ecto.Changeset.change(crop: crop) |> Repo.update()

  @doc "Revient au cadrage automatique (sujet de l'image) ; nil pour une image générique."
  def auto_crop(%Token{} = token) do
    crop =
      with true <- token.content_type != "image/svg+xml",
           {:ok, abs} <- Storage.absolute_path(token.image_path),
           do: Framing.crop(abs),
           else: (_ -> nil)

    set_crop(token, crop)
  end

  @doc "Jeton par défaut d'une carte (nil si elle n'en a pas)."
  def token_for_card(%{user_id: uid, id: id}), do: Repo.get_by(Token, user_id: uid, card_id: id)

  @doc """
  La carte reçoit une illustration : son jeton générique (initiales) la prend,
  cadré sur le sujet. Un jeton qui montrait son ancienne illustration
  (`old_image`) suit la nouvelle ; une image choisie à la main reste.
  """
  def refresh_from_card(card, old_image \\ nil) do
    with %Token{} = token <- token_for_card(card),
         true <-
           token.content_type == "image/svg+xml" or same_image?(token.image_path, old_image),
         path when is_binary(path) <- card.image_path,
         {:ok, rel} <- Storage.copy(path, card.user_id, :tokens) do
      crop =
        with {:ok, abs} <- Storage.absolute_path(rel), do: Framing.crop(abs), else: (_ -> nil)

      {:ok, updated} =
        token
        |> Ecto.Changeset.change(
          image_path: rel,
          content_type: card.image_content_type,
          crop: crop
        )
        |> Repo.update()

      Storage.delete(token.image_path)
      {:ok, updated}
    else
      _ -> :ok
    end
  end

  @doc """
  La carte perd son illustration (`old`, son ancienne) : le jeton qui la
  montrait revient au disque à ses initiales ; une image choisie à la main reste.
  """
  def reset_from_card(%{image_path: old} = card) do
    with %Token{} = token <- token_for_card(card),
         true <- same_image?(token.image_path, old),
         {:ok, rel} <- Storage.store_generated(generic_svg(card), card.user_id, :tokens, "svg") do
      {:ok, updated} =
        token
        |> Ecto.Changeset.change(image_path: rel, content_type: "image/svg+xml", crop: nil)
        |> Repo.update()

      Storage.delete(token.image_path)
      {:ok, updated}
    else
      _ -> :ok
    end
  end

  # L'image du jeton est-elle la copie de cette illustration ? (sinon elle a été
  # choisie à la main : on n'y touche pas)
  defp same_image?(token_path, card_path)
       when is_binary(token_path) and is_binary(card_path) do
    with {:ok, a} <- Storage.absolute_path(token_path),
         {:ok, b} <- Storage.absolute_path(card_path),
         {:ok, bytes} <- File.read(a),
         {:ok, ^bytes} <- File.read(b) do
      true
    else
      _ -> false
    end
  end

  defp same_image?(_, _), do: false

  @doc """
  Jeton d'une fiche de PNJ / monstre : son illustration si elle existe, sinon un
  jeton générique (initiales). Taille d'après la catégorie de taille de la fiche
  (G : 2 po, TG : 3 po, Gig : 4 po, sinon 1 po). Un seul jeton par fiche : s'il
  existe déjà, il est renvoyé tel quel.
  """
  def create_token_from_card(user, card) do
    case Repo.get_by(Token, user_id: user.id, card_id: card.id) do
      %Token{} = token ->
        {:ok, token}

      nil ->
        {rel, type} =
          case card.image_path && Storage.copy(card.image_path, user.id, :tokens) do
            {:ok, rel} ->
              {rel, card.image_content_type}

            _ ->
              {elem(Storage.store_generated(generic_svg(card), user.id, :tokens, "svg"), 1),
               "image/svg+xml"}
          end

        size = size_from_meta(get_in(card.data, ["meta"]) || "")

        # Cadrage sur le visage ou la créature (image de la fiche seulement).
        crop =
          with true <- type != "image/svg+xml",
               {:ok, abs} <- Storage.absolute_path(rel),
               do: Framing.crop(abs),
               else: (_ -> nil)

        attrs = %{
          "name" => String.slice(card.name, 0, 120),
          "image_path" => rel,
          "content_type" => type,
          "width_in" => size,
          "height_in" => size,
          "shape" => "circle",
          "card_id" => card.id,
          "crop" => crop
        }

        with {:ok, token} <-
               %Token{user_id: user.id} |> Token.create_changeset(attrs) |> Repo.insert() do
          Logger.info("Jeton créé depuis la fiche « #{card.name} »",
            event: :token_from_card,
            token_id: token.id
          )

          {:ok, token}
        end
    end
  end

  @doc """
  Remet le jeton d'une fiche à la taille de sa créature quand la description de
  la fiche change (`old_meta` : l'ancienne). Un jeton que l'utilisateur a
  redimensionné garde sa taille.
  """
  def resize_card_token(card, old_meta) do
    old = size_from_meta(old_meta)
    new = size_from_meta(get_in(card.data || %{}, ["meta"]))

    with true <- new != old,
         %Token{width_in: ^old, height_in: ^old} = token <-
           Repo.get_by(Token, user_id: card.user_id, card_id: card.id) do
      update_token(token, %{width_in: new, height_in: new})
    else
      _ -> :ok
    end
  end

  @doc """
  Taille du jeton (pouces) d'après « de taille G », « taille TG »… Le nom du
  monstre qui précède (« Crabe gigantesque — Bête de taille G ») ne compte pas.
  """
  def size_from_meta(meta) do
    m = (meta || "") |> String.split(" — ") |> List.last() |> String.downcase()

    cond do
      m =~ ~r/\btaille\s+gig?\b|gigantesque/u -> 4.0
      m =~ ~r/\btaille\s+tg\b|tr[eè]s\s+grande/u -> 3.0
      m =~ ~r/\btaille\s+g\b|\bgrande\s+taille|taille\s+grande/u -> 2.0
      true -> 1.0
    end
  end

  @kind_colors %{
    "monster" => "#7a200d",
    "npc" => "#2f5d3a",
    "minor_npc" => "#4f7a45",
    "player" => "#1d4e6b",
    "spell" => "#1f4b7a",
    "item" => "#5b3d8a",
    "table" => "#6b5a2e"
  }

  @doc "Jeton générique : disque coloré selon le type, initiales du nom."
  def generic_svg(card) do
    color = Map.get(@kind_colors, card.kind, "#444444")
    letters = initials(card.name)
    size = if String.length(letters) > 1, do: 78, else: 96

    """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 200" width="400" height="400">
      <defs><radialGradient id="g" cx="40%" cy="35%" r="75%">
        <stop offset="0" stop-color="#ffffff" stop-opacity="0.35"/>
        <stop offset="1" stop-color="#000000" stop-opacity="0.35"/>
      </radialGradient></defs>
      <circle cx="100" cy="100" r="100" fill="#{color}"/>
      <circle cx="100" cy="100" r="100" fill="url(#g)"/>
      <circle cx="100" cy="100" r="86" fill="none" stroke="#ffffff" stroke-opacity="0.85" stroke-width="5"/>
      <circle cx="100" cy="100" r="78" fill="none" stroke="#ffffff" stroke-opacity="0.5" stroke-width="1.5"/>
      <text x="100" y="104" text-anchor="middle" dominant-baseline="middle" font-family="Georgia, 'Times New Roman', serif" font-weight="bold" font-size="#{size}" fill="#ffffff">#{escape(letters)}</text>
    </svg>
    """
  end

  @small_words ~w(de des du la le les l d un une et à au aux of the)

  defp initials(name) do
    words =
      name
      |> String.split(~r/[\s'’\-]+/u, trim: true)
      |> Enum.reject(&(String.downcase(&1) in @small_words))

    words
    |> Enum.take(2)
    |> Enum.map_join(&String.first/1)
    |> String.upcase()
    |> case do
      "" -> "?"
      l -> l
    end
  end

  defp escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
  end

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
