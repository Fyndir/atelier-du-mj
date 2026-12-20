defmodule AtelierMj.Dungeons do
  @moduledoc """
  Donjons d'un utilisateur : des étages qui réunissent chacun une carte
  (tuiles), une planche de jetons et des cartes de PNJ / monstres et d'objets
  magiques. Les éléments eux-mêmes restent dans leurs bibliothèques (cartes,
  jetons, cartes D&D) : un donjon ne fait que les référencer.
  """
  import Ecto.Query
  require Logger

  alias AtelierMj.{Cards, Maps, Repo, Storage, Tokens}

  alias AtelierMj.Dungeons.{
    Dungeon,
    Event,
    EventCreature,
    EventItem,
    EventPlacement,
    Level,
    Piece
  }

  @max_levels 20

  def max_levels, do: @max_levels

  @doc """
  Libellé « donjon — nom », sans répéter le donjon quand le nom commence déjà
  par lui (« Île de Yonder — niveau 1 »).
  """
  def label(dungeon_name, name) do
    norm = fn s -> s |> to_string() |> String.downcase() |> String.trim() end

    cond do
      name in [nil, ""] -> dungeon_name
      String.starts_with?(norm.(name), norm.(dungeon_name)) -> name
      true -> "#{dungeon_name} — #{name}"
    end
  end

  def list_dungeons(user) do
    Repo.all(
      from d in Dungeon,
        where: d.user_id == ^user.id,
        # Donjons d'une campagne : dans l'ordre du livre (page, puis création),
        # campagne par campagne ; les autres, du plus récent au plus ancien.
        order_by: [
          asc: is_nil(d.campaign_id),
          desc: d.campaign_id,
          asc_nulls_last: d.book_page,
          asc: fragment("CASE WHEN ? IS NULL THEN NULL ELSE ? END", d.campaign_id, d.id),
          desc: d.updated_at,
          desc: d.id
        ],
        preload: [:levels]
    )
  end

  @doc "Donjon de l'utilisateur, étages (avec carte et planche) préchargés."
  def get_dungeon(user, id) do
    case Repo.get_by(Dungeon, id: id, user_id: user.id) do
      nil -> nil
      dungeon -> Repo.preload(dungeon, levels: [:map, :sheet])
    end
  end

  def change_dungeon(dungeon, attrs \\ %{}), do: Dungeon.changeset(dungeon, attrs)

  @doc "Crée un donjon et ses `levels` étages (1 à #{@max_levels})."
  def create_dungeon(user, attrs) do
    count =
      attrs
      |> Map.get("levels", Map.get(attrs, :levels, 1))
      |> to_string()
      |> Integer.parse()
      |> case do
        {n, _} -> n |> max(1) |> min(@max_levels)
        :error -> 1
      end

    Repo.transaction(fn ->
      with {:ok, dungeon} <-
             %Dungeon{user_id: user.id} |> Dungeon.changeset(attrs) |> Repo.insert() do
        for _ <- 1..count, do: {:ok, _} = add_level(user, dungeon)

        Logger.info("Donjon créé « #{dungeon.name} » (#{count} étage(s))",
          event: :dungeon_created
        )

        get_dungeon(user, dungeon.id)
      else
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
  end

  def update_dungeon(dungeon, attrs), do: dungeon |> Dungeon.changeset(attrs) |> Repo.update()

  def delete_dungeon(user, %Dungeon{} = dungeon) do
    dungeon = Repo.preload(dungeon, :levels)

    result =
      Repo.transaction(fn ->
        for level <- dungeon.levels, do: delete_level_sheet(user, level)
        Repo.delete!(dungeon)
      end)

    if dungeon.cover_path, do: Storage.delete(dungeon.cover_path)
    result
  end

  @doc """
  Image du donjon choisie à la main (fichier envoyé) : dessus de la boîte
  commandée pour ce donjon. Remplace la précédente.
  """
  def set_cover(%Dungeon{} = dungeon, tmp_path) do
    with {:ok, rel, _info} <- Storage.store_image(tmp_path, dungeon.user_id, :covers),
         {:ok, updated} <- dungeon |> Dungeon.cover_changeset(rel) |> Repo.update() do
      if dungeon.cover_path, do: Storage.delete(dungeon.cover_path)
      {:ok, updated}
    end
  end

  @doc "Retire l'image du donjon (la boîte reprend la couverture du livre)."
  def remove_cover(%Dungeon{cover_path: nil} = dungeon), do: {:ok, dungeon}

  def remove_cover(%Dungeon{} = dungeon) do
    with {:ok, updated} <- dungeon |> Dungeon.cover_changeset(nil) |> Repo.update() do
      Storage.delete(dungeon.cover_path)
      {:ok, updated}
    end
  end

  # --- Étages ----------------------------------------------------------------------

  @doc "Ajoute un étage en fin de donjon, avec sa planche de jetons."
  def add_level(user, %Dungeon{} = dungeon) do
    position =
      (Repo.one(from l in Level, where: l.dungeon_id == ^dungeon.id, select: max(l.position)) || 0) +
        1

    name = "Étage #{position}"

    with {:ok, sheet} <- Tokens.create_sheet(user, %{name: label(dungeon.name, name)}) do
      %Level{dungeon_id: dungeon.id}
      |> Level.changeset(%{name: name, position: position, sheet_id: sheet.id})
      |> Repo.insert()
    end
  end

  def get_level(user, dungeon_id, level_id) do
    Repo.one(
      from l in Level,
        join: d in Dungeon,
        on: d.id == l.dungeon_id,
        where: l.id == ^level_id and d.id == ^dungeon_id and d.user_id == ^user.id,
        preload: [:map, :sheet]
    )
  end

  @doc "Niveaux qui ont ces maps pour plan (`%{map_id => level}`) : le mode interactif d'une carte."
  def levels_for_maps(user, map_ids) do
    from(l in Level,
      join: d in Dungeon,
      on: d.id == l.dungeon_id,
      where: l.map_id in ^map_ids and d.user_id == ^user.id,
      order_by: [asc: l.id]
    )
    |> Repo.all()
    |> Enum.reduce(%{}, fn l, acc -> Map.put_new(acc, l.map_id, l) end)
  end

  def rename_level(level, name), do: level |> Level.changeset(%{name: name}) |> Repo.update()

  def delete_level(user, %Level{} = level) do
    Repo.transaction(fn ->
      delete_level_sheet(user, level)
      Repo.delete!(level)
      renumber(level.dungeon_id)
    end)
  end

  @doc "Monte (`-1`) ou descend (`+1`) un étage."
  def move_level(%Level{} = level, delta) when delta in [-1, 1] do
    other =
      Repo.one(
        from l in Level,
          where: l.dungeon_id == ^level.dungeon_id and l.position == ^(level.position + delta)
      )

    if other do
      Repo.transaction(fn ->
        Repo.update!(Level.changeset(other, %{position: level.position}))
        Repo.update!(Level.changeset(level, %{position: other.position}))
      end)
    else
      {:ok, :unchanged}
    end
  end

  defp renumber(dungeon_id) do
    from(l in Level, where: l.dungeon_id == ^dungeon_id, order_by: [asc: l.position, asc: l.id])
    |> Repo.all()
    |> Enum.with_index(1)
    |> Enum.each(fn {l, i} ->
      if l.position != i, do: Repo.update!(Level.changeset(l, %{position: i}))
    end)
  end

  defp delete_level_sheet(user, %Level{sheet_id: id}) when is_integer(id) do
    if sheet = Tokens.get_sheet(user, id), do: Tokens.delete_sheet(sheet)
  end

  defp delete_level_sheet(_user, _level), do: :ok

  # --- Contenu d'un étage --------------------------------------------------------------

  @doc "Associe une carte de la bibliothèque (ou aucune avec `nil`)."
  def set_map(user, %Level{} = level, nil), do: update_level(user, level, %{map_id: nil})

  def set_map(user, %Level{} = level, map_id) do
    case Maps.get_map(user, map_id) do
      nil -> {:error, :not_found}
      map -> update_level(user, level, %{map_id: map.id})
    end
  end

  @doc """
  Ajoute une carte D&D à l'étage : `:npc` (PNJ / monstres), `:item` (objets) ou
  `:table` ; un tableau de référence va toujours parmi les tableaux.
  """
  def add_card(user, %Level{} = level, card_id, role) when role in [:npc, :item, :table] do
    case Cards.get_card(user, card_id) do
      nil ->
        {:error, :not_found}

      card ->
        field = field(if card.kind == "table", do: :table, else: role)
        ids = Map.fetch!(level, field)

        if card.id in ids,
          do: {:ok, level},
          else: update_level(user, level, %{field => ids ++ [card.id]})
    end
  end

  def remove_card(user, %Level{} = level, card_id, role) when role in [:npc, :item, :table] do
    field = field(role)
    update_level(user, level, %{field => List.delete(Map.fetch!(level, field), card_id)})
  end

  defp field(:npc), do: :card_ids
  defp field(:item), do: :item_ids
  defp field(:table), do: :table_ids

  @doc "Cartes D&D de l'étage, dans l'ordre d'ajout (les cartes supprimées sont ignorées)."
  def level_cards(user, %Level{} = level, role) do
    Cards.get_cards(user, Map.fetch!(level, field(role)))
  end

  @doc "Planche de jetons de l'étage (recréée si elle a été supprimée)."
  def level_sheet(user, %Level{} = level) do
    case level.sheet_id && Tokens.get_sheet(user, level.sheet_id) do
      nil ->
        dungeon = Repo.get!(Dungeon, level.dungeon_id)
        {:ok, sheet} = Tokens.create_sheet(user, %{name: label(dungeon.name, level.name)})
        {:ok, _} = update_level(user, level, %{sheet_id: sheet.id})
        sheet

      sheet ->
        sheet
    end
  end

  @doc "Crée un jeton depuis une fiche (PNJ / monstre) et l'ajoute à la planche de l'étage."
  def add_token_from_card(user, %Level{} = level, card_id) do
    with %{} = card <- Cards.get_card(user, card_id) || {:error, :not_found},
         {:ok, token} <- Tokens.create_token_from_card(user, card) do
      sheet = level_sheet(user, level)
      current = Enum.find(sheet.items, &(&1.token_id == token.id))
      Tokens.set_item(sheet, token.id, %{quantity: ((current && current.quantity) || 0) + 1})
    end
  end

  defp update_level(_user, level, attrs) do
    with {:ok, level} <- level |> Level.changeset(attrs) |> Repo.update() do
      Repo.update_all(from(d in Dungeon, where: d.id == ^level.dungeon_id),
        set: [updated_at: DateTime.utc_now() |> DateTime.truncate(:second)]
      )

      {:ok, Repo.preload(level, [:map, :sheet], force: true)}
    end
  end

  # --- Points d'intérêt ----------------------------------------------------------------------

  def list_events(%Dungeon{id: id}) do
    Repo.all(from e in Event, where: e.dungeon_id == ^id, order_by: [asc: e.number, asc: e.id])
  end

  def get_event(%Dungeon{id: dungeon_id}, id),
    do: Repo.get_by(Event, id: id, dungeon_id: dungeon_id)

  @doc "Ajoute un point d'intérêt, numéroté à la suite."
  def add_event(%Dungeon{} = dungeon, attrs \\ %{}) do
    number =
      (Repo.one(from e in Event, where: e.dungeon_id == ^dungeon.id, select: max(e.number)) || 0) +
        1

    attrs =
      attrs
      |> Map.new(fn {k, v} -> {to_string(k), v} end)
      |> Map.put("number", number)
      |> Map.put_new("title", "Point d'intérêt #{number}")

    %Event{dungeon_id: dungeon.id} |> Event.changeset(attrs) |> Repo.insert()
  end

  @doc """
  Numérote les points d'intérêt dans l'ordre de leurs codes (« O1. … », « O2. … »),
  quel que soit leur niveau. Sans code partout (ou en double), rien ne change.
  """
  def renumber_events_by_code(%Dungeon{} = dungeon) do
    events = Repo.all(from e in Event, where: e.dungeon_id == ^dungeon.id, order_by: e.number)

    codes =
      Enum.map(events, fn e ->
        case Regex.run(~r/^\p{L}{0,3}(\d+)\./u, e.title || "") do
          [_, n] -> String.to_integer(n)
          _ -> nil
        end
      end)

    if events != [] and nil not in codes and length(Enum.uniq(codes)) == length(codes) do
      events
      |> Enum.zip(codes)
      |> Enum.sort_by(&elem(&1, 1))
      |> Enum.with_index(1)
      |> Enum.each(fn {{e, _}, n} ->
        if e.number != n, do: e |> Ecto.Changeset.change(number: n) |> Repo.update!()
      end)
    end

    :ok
  end

  def update_event(%Event{} = event, attrs) do
    attrs = Map.drop(Map.new(attrs, fn {k, v} -> {to_string(k), v} end), ["number"])

    attrs =
      case attrs["level_id"] do
        "" -> Map.put(attrs, "level_id", nil)
        _ -> attrs
      end

    with {:ok, updated} <- event |> Event.changeset(attrs) |> moved_level(event) |> Repo.update() do
      # Passé sur un étage où il figurait déjà en plus : il n'y est plus « en plus ».
      if updated.level_id, do: remove_event_level(updated, updated.level_id)

      # Ses créatures changent d'étage avec lui.
      if updated.level_id != event.level_id do
        user = owner(event)

        for c <- list_event_creatures(updated) do
          shift_creature(user, event.level_id, c.card, -c.count)
          shift_creature(user, updated.level_id, c.card, c.count)
        end

        for i <- list_event_items(updated) do
          shift_item(user, event.level_id, i.card, :remove)
          shift_item(user, updated.level_id, i.card, :add)
        end
      end

      {:ok, updated}
    end
  end

  # --- Créatures des points d'intérêt -------------------------------------------------

  @doc "Créatures des points d'intérêt du donjon, par point : `%{event_id => [créature]}`."
  def creatures_by_event(%Dungeon{id: id}) do
    Repo.all(
      from c in EventCreature,
        join: e in assoc(c, :event),
        join: card in assoc(c, :card),
        where: e.dungeon_id == ^id,
        order_by: [card.name, c.id],
        preload: [card: card]
    )
    |> Enum.group_by(& &1.event_id)
  end

  @doc "Créatures d'un point d'intérêt, avec leur carte."
  def list_event_creatures(%Event{id: id}) do
    Repo.all(
      from c in EventCreature,
        join: card in assoc(c, :card),
        where: c.event_id == ^id,
        order_by: [card.name, c.id],
        preload: [card: card]
    )
  end

  @doc """
  Fixe le nombre d'une créature à un point d'intérêt (0 la retire). L'étage du
  point suit : carte de la créature et jetons sur sa planche.
  """
  def set_event_creature(user, %Event{} = event, card_id, count) when is_integer(count) do
    case Cards.get_card(user, card_id) do
      nil ->
        {:error, :not_found}

      card ->
        link_creature(event, card, count, sync: true)
        {:ok, list_event_creatures(event)}
    end
  end

  @doc false
  # `sync: false` (import) : la planche de l'étage est déjà à jour.
  def link_creature(%Event{} = event, card, count, opts \\ []) do
    current = Repo.get_by(EventCreature, event_id: event.id, card_id: card.id)
    old = (current && current.count) || 0
    count = max(count, 0)

    cond do
      count == 0 and current != nil -> Repo.delete!(current)
      count == 0 -> :ok
      current != nil -> current |> Ecto.Changeset.change(count: count) |> Repo.update!()
      true -> Repo.insert!(%EventCreature{event_id: event.id, card_id: card.id, count: count})
    end

    if Keyword.get(opts, :sync, true),
      do: shift_creature(owner(event), event.level_id, card, count - old)

    :ok
  end

  @doc false
  # Apport (delta > 0) ou départ de créatures d'un étage : jetons sur sa planche,
  # et sa carte, retirée quand plus aucune n'y reste.
  def shift_creature(_user, nil, _card, _delta), do: :ok
  def shift_creature(_user, _level_id, _card, 0), do: :ok

  def shift_creature(user, level_id, card, delta) do
    level = Repo.get!(Level, level_id)

    token =
      if delta > 0,
        do: elem(Tokens.create_token_from_card(user, card), 1),
        else: Repo.get_by(AtelierMj.Tokens.Token, user_id: user.id, card_id: card.id)

    left =
      case token do
        %AtelierMj.Tokens.Token{} ->
          sheet = level_sheet(user, level)
          current = Enum.find(sheet.items, &(&1.token_id == token.id))
          left = max(((current && current.quantity) || 0) + delta, 0)
          Tokens.set_quantity(sheet, token.id, left)
          left

        _ ->
          0
      end

    level = Repo.get!(Level, level_id)

    cond do
      delta > 0 ->
        add_card(user, level, card.id, :npc)

      left == 0 and not creature_on_level?(level_id, card.id) ->
        remove_card(user, level, card.id, :npc)

      true ->
        {:ok, level}
    end
  end

  # --- Objets des points d'intérêt ---------------------------------------------------

  @doc "Objets des points d'intérêt du donjon, par point : `%{event_id => [objet]}`."
  def items_by_event(%Dungeon{id: id}) do
    Repo.all(
      from i in EventItem,
        join: e in assoc(i, :event),
        join: card in assoc(i, :card),
        where: e.dungeon_id == ^id,
        order_by: [card.name, i.id],
        preload: [card: card]
    )
    |> Enum.group_by(& &1.event_id)
  end

  @doc """
  Inscrit sur chaque carte (`data["place"]`, non enregistré) le point d'intérêt
  où elle se trouve dans ces donjons : « F21. Le haut-fourneau », ou les codes
  seuls s'il y en a plusieurs (« F3, F21 »).
  """
  def put_places(cards, dungeon_ids) do
    ids = Enum.map(cards, & &1.id)

    places =
      for schema <- [EventCreature, EventItem],
          row <-
            Repo.all(
              from x in schema,
                join: e in assoc(x, :event),
                where: e.dungeon_id in ^dungeon_ids and x.card_id in ^ids,
                order_by: [e.dungeon_id, e.number, e.id],
                select: {x.card_id, {e.number, e.title}}
            ) do
        row
      end
      |> Enum.group_by(&elem(&1, 0), fn {_, {number, title}} -> place(number, title) end)

    Enum.map(cards, fn card ->
      case places[card.id] do
        nil -> card
        [{code, name}] -> put_place(card, "#{code}. #{name}")
        many -> put_place(card, many |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.join(", "))
      end
    end)
  end

  defp put_place(card, place), do: %{card | data: Map.put(card.data || %{}, "place", place)}

  # Code du livre (« F21. Le haut-fourneau »), sinon le numéro du point.
  defp place(number, title) do
    case Regex.run(~r/^(\p{Lu}{0,3}\d+\p{Ll}?)\.\s+(.+)$/su, title || "") do
      [_, code, name] -> {code, name}
      _ -> {"#{number}", title}
    end
  end

  @doc "Objets d'un point d'intérêt, avec leur carte."
  def list_event_items(%Event{id: id}) do
    Repo.all(
      from i in EventItem,
        join: card in assoc(i, :card),
        where: i.event_id == ^id,
        order_by: [card.name, i.id],
        preload: [card: card]
    )
  end

  @doc """
  Ajoute (`true`) ou retire (`false`) un objet d'un point d'intérêt ; sa carte
  suit sur l'étage du point.
  """
  def set_event_item(user, %Event{} = event, card_id, present?) do
    case Cards.get_card(user, card_id) do
      nil ->
        {:error, :not_found}

      card ->
        link_item(event, card, present?, sync: true)
        {:ok, list_event_items(event)}
    end
  end

  @doc false
  # `sync: false` (import) : l'étage a déjà la carte.
  def link_item(%Event{} = event, card, present?, opts \\ []) do
    current = Repo.get_by(EventItem, event_id: event.id, card_id: card.id)

    case {present?, current} do
      {true, nil} -> Repo.insert!(%EventItem{event_id: event.id, card_id: card.id})
      {false, %EventItem{}} -> Repo.delete!(current)
      _ -> :ok
    end

    if Keyword.get(opts, :sync, true) and present? != (current != nil),
      do: shift_item(owner(event), event.level_id, card, if(present?, do: :add, else: :remove))

    :ok
  end

  @doc false
  # Arrivée ou départ d'un objet sur un étage : sa carte y est tant qu'un point
  # de l'étage le garde.
  def shift_item(_user, nil, _card, _how), do: :ok

  def shift_item(user, level_id, card, :add),
    do: add_card(user, Repo.get!(Level, level_id), card.id, :item)

  def shift_item(user, level_id, card, :remove) do
    held? =
      Repo.exists?(
        from i in EventItem,
          join: e in assoc(i, :event),
          where: e.level_id == ^level_id and i.card_id == ^card.id
      )

    if held?, do: :ok, else: remove_card(user, Repo.get!(Level, level_id), card.id, :item)
  end

  defp creature_on_level?(level_id, card_id) do
    Repo.exists?(
      from c in EventCreature,
        join: e in assoc(c, :event),
        where: e.level_id == ^level_id and c.card_id == ^card_id
    )
  end

  defp owner(%Event{dungeon_id: id}) do
    Repo.one!(
      from u in AtelierMj.Accounts.User,
        join: d in Dungeon,
        on: d.user_id == u.id,
        where: d.id == ^id
    )
  end

  # Changement d'étage : la position sur l'ancien plan n'a plus de sens, et le
  # déclencheur (« Marqueur 7 du plan « Gouffre » ») nomme le nouveau plan.
  defp moved_level(changeset, event) do
    case Ecto.Changeset.fetch_change(changeset, :level_id) do
      {:ok, level_id} ->
        name = level_id && Repo.one(from l in Level, where: l.id == ^level_id, select: l.name)
        trigger = Ecto.Changeset.get_field(changeset, :trigger)

        trigger =
          if name && is_binary(trigger),
            do: Regex.replace(~r/(du plan « ).+?( »)/u, trigger, "\\g{1}#{name}\\g{2}"),
            else: trigger

        changeset
        |> Ecto.Changeset.put_change(:x, nil)
        |> Ecto.Changeset.put_change(:y, nil)
        |> Ecto.Changeset.put_change(:trigger, trigger)
        |> tap(fn _ ->
          Logger.info("Point d'intérêt « #{event.title} » déplacé d'étage", event: :event_moved)
        end)

      :error ->
        changeset
    end
  end

  @doc "Supprime un point d'intérêt ; les suivants sont renumérotés."
  def delete_event(%Event{} = event) do
    # Ses créatures quittent l'étage avec lui.
    user = owner(event)

    for c <- list_event_creatures(event) do
      Repo.delete!(c)
      shift_creature(user, event.level_id, c.card, -c.count)
    end

    for i <- list_event_items(event) do
      Repo.delete!(i)
      shift_item(user, event.level_id, i.card, :remove)
    end

    Repo.transaction(fn ->
      Repo.delete!(event)

      from(e in Event,
        where: e.dungeon_id == ^event.dungeon_id,
        order_by: [asc: e.number, asc: e.id]
      )
      |> Repo.all()
      |> Enum.with_index(1)
      |> Enum.each(fn {e, i} ->
        if e.number != i, do: Repo.update!(Event.changeset(e, %{number: i}))
      end)
    end)
  end

  # --- Points d'intérêt sur plusieurs plans ----------------------------------------

  @doc """
  Étages où le point d'intérêt figure aussi (puits, ascenseur…), hors le sien :
  `[%EventPlacement{}]` du donjon, par point : `%{event_id => [placement]}`.
  """
  def placements_by_event(%Dungeon{id: id}) do
    from(p in EventPlacement,
      join: e in Event,
      on: e.id == p.event_id,
      where: e.dungeon_id == ^id,
      order_by: [asc: p.level_id]
    )
    |> Repo.all()
    |> Enum.group_by(& &1.event_id)
  end

  @doc """
  Points d'intérêt sur le plan d'un étage : les siens, puis ceux d'autres
  étages qui y figurent aussi, à leur position sur ce plan (`shown_on` : l'étage).
  """
  def events_on_level(events, placements, level_id) do
    own = Enum.filter(events, &(&1.level_id == level_id))

    shared =
      for e <- events,
          e.level_id != level_id,
          p <- Map.get(placements, e.id, []),
          p.level_id == level_id,
          do: %{e | x: p.x, y: p.y, shown_on: level_id}

    Enum.sort_by(own ++ shared, &{&1.number, &1.id})
  end

  @doc "Le point d'intérêt figure aussi sur le plan de cet étage (sans position)."
  def add_event_level(%Event{} = event, level_id) do
    if level_id == event.level_id do
      {:error, :own_level}
    else
      %EventPlacement{event_id: event.id, level_id: level_id}
      |> Repo.insert(on_conflict: :nothing, conflict_target: [:event_id, :level_id])
    end
  end

  @doc "Le point d'intérêt ne figure plus sur le plan de cet étage."
  def remove_event_level(%Event{} = event, level_id) do
    from(p in EventPlacement, where: p.event_id == ^event.id and p.level_id == ^level_id)
    |> Repo.delete_all()

    :ok
  end

  @doc """
  Place le point d'intérêt sur le plan d'un étage : le sien, ou un autre où il
  figure aussi. Rend le point tel qu'il s'affiche sur cet étage.
  """
  def place_event_on(%Event{} = event, level_id, x, y) do
    if level_id == event.level_id do
      place_event(%{event | shown_on: nil}, x, y)
    else
      {x, y} = if x == nil, do: {nil, nil}, else: {clamp01(x), clamp01(y)}

      case Repo.get_by(EventPlacement, event_id: event.id, level_id: level_id) do
        nil ->
          {:error, :not_found}

        p ->
          p |> Ecto.Changeset.change(x: x, y: y) |> Repo.update!()
          {:ok, %{event | x: x, y: y, shown_on: level_id}}
      end
    end
  end

  # --- Mode interactif ---------------------------------------------------------------

  @doc """
  Taille d'une case (1,5 m) sur le plan de l'étage, en fraction de sa largeur :
  réglée en mode interactif, sinon celle du calibrage du plan, sinon nil.
  """
  def play_cell(%Level{play_cell: cell}) when is_number(cell), do: cell

  def play_cell(%Level{map: %{cell_w_px: w, width_px: total, gridless: false}})
      when is_number(w) and is_integer(total) and total > 0,
      do: w / total

  def play_cell(_), do: nil

  @doc "Règle la taille d'une case du plan de l'étage pour le mode interactif."
  def set_play_cell(%Level{} = level, cell) when is_number(cell) do
    level
    |> Ecto.Changeset.change(play_cell: cell |> max(0.004) |> min(0.25) |> Float.round(5))
    |> Repo.update()
  end

  @doc "Place un point d'intérêt sur le plan de son étage (x, y entre 0 et 1) ; nil l'enlève."
  def place_event(%Event{} = event, nil, nil),
    do: event |> Event.position_changeset(nil, nil) |> Repo.update()

  def place_event(%Event{} = event, x, y),
    do: event |> Event.position_changeset(clamp01(x), clamp01(y)) |> Repo.update()

  @doc "Jetons posés sur le plan de l'étage, avec leur carte."
  def list_pieces(%Level{id: id}) do
    Repo.all(from p in Piece, where: p.level_id == ^id, order_by: [asc: p.id], preload: :card)
  end

  @doc """
  Fait apparaître `count` jetons d'une carte autour du point d'intérêt (au
  centre du plan s'il n'est pas placé), numérotés à la suite de ceux déjà posés
  (« Harpie 1 », « Harpie 2 »…).

  Les jetons sont serrés case par case autour du point (le point, puis les
  cases qui l'entourent, anneau par anneau), sans recouvrir les jetons déjà
  posés : ils restent dans la pièce. Options : `:cell` (taille d'une case en
  fraction de la largeur du plan), `:ratio` (largeur / hauteur du plan).
  """
  def spawn_pieces(user, %Level{} = level, card_id, count, event \\ nil, opts \\ []) do
    with %{} = card <- Cards.get_card(user, card_id) || {:error, :not_found} do
      count = count |> max(1) |> min(30)
      {cx, cy} = if event && event.x, do: {event.x, event.y}, else: {0.5, 0.5}
      cell = Keyword.get(opts, :cell) || play_cell(level) || 0.025
      ratio = Keyword.get(opts, :ratio) || map_ratio(level)
      size = Tokens.size_from_meta(get_in(card.data || %{}, ["meta"]) || "")

      existing = list_pieces(level)

      taken = Enum.count(existing, &(&1.card_id == card.id))

      occupied =
        Enum.map(existing, fn p ->
          s = Tokens.size_from_meta(get_in(p.card.data || %{}, ["meta"]) || "")
          {p.x, p.y, s * cell}
        end)

      spots = free_spots(cx, cy, size * cell, ratio, occupied, count)
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      rows =
        for {{x, y}, k} <- Enum.with_index(spots) do
          %{
            level_id: level.id,
            card_id: card.id,
            event_id: event && event.id,
            label: String.slice("#{card.name} #{taken + k + 1}", 0, 120),
            x: clamp01(x),
            y: clamp01(y),
            inserted_at: now,
            updated_at: now
          }
        end

      {n, _} = Repo.insert_all(Piece, rows)
      {:ok, n}
    end
  end

  defp map_ratio(%Level{map: %{width_px: w, height_px: h}}) when is_integer(h) and h > 0,
    do: w / h

  defp map_ratio(_), do: 1.0

  # Cases libres autour du point, anneau par anneau (le point d'abord). Les
  # distances sont en largeur du plan ; `ratio` convertit les hauteurs.
  defp free_spots(cx, cy, step, ratio, occupied, count) do
    0..60
    |> Stream.flat_map(&ring(&1))
    |> Stream.map(fn {i, j} -> {cx + i * step, cy + j * step * ratio} end)
    |> Stream.filter(fn {x, y} -> x >= 0 and x <= 1 and y >= 0 and y <= 1 end)
    |> Enum.reduce_while({[], occupied}, fn {x, y} = spot, {acc, occ} ->
      free? =
        Enum.all?(occ, fn {ox, oy, os} ->
          dx = abs(x - ox)
          dy = abs(y - oy) / ratio
          max(dx, dy) >= (step + os) / 2 * 0.95
        end)

      acc = if free?, do: [spot | acc], else: acc
      occ = if free?, do: [{x, y, step} | occ], else: occ
      if length(acc) >= count, do: {:halt, {acc, occ}}, else: {:cont, {acc, occ}}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  # Cases de l'anneau r autour du point (0 : le point lui-même), les plus
  # proches d'abord.
  defp ring(0), do: [{0, 0}]

  defp ring(r) do
    for i <- -r..r, j <- -r..r, max(abs(i), abs(j)) == r do
      {i, j}
    end
    |> Enum.sort_by(fn {i, j} -> i * i + j * j end)
  end

  def move_piece(%Level{id: level_id}, id, x, y) do
    case Repo.get_by(Piece, id: id, level_id: level_id) do
      nil -> {:error, :not_found}
      piece -> piece |> Piece.changeset(%{x: clamp01(x), y: clamp01(y)}) |> Repo.update()
    end
  end

  def remove_piece(%Level{id: level_id}, id) do
    Repo.delete_all(from p in Piece, where: p.id == ^id and p.level_id == ^level_id)
    :ok
  end

  @doc "Retire tous les jetons du plan de l'étage."
  def clear_pieces(%Level{id: level_id}) do
    Repo.delete_all(from p in Piece, where: p.level_id == ^level_id)
    :ok
  end

  defp clamp01(v) when is_number(v), do: (v * 1.0) |> max(0.0) |> min(1.0)
end
