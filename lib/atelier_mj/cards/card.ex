defmodule AtelierMj.Cards.Card do
  @moduledoc """
  Carte de jeu D&D 2024 : monstre, PNJ, objet magique ou tableau de référence.

  Le contenu est stocké dans `data` (JSON), avec des champs propres à chaque
  type (voir `fields/1`). Les sections de monstre (Traits, Actions…) sont des
  listes `%{"title" => …, "text" => …}` où chaque ligne du texte est une entrée
  « Nom. Description ».
  """
  use Ecto.Schema
  import Ecto.Changeset

  @kinds ~w(monster npc minor_npc player spell item table)

  @fields %{
    "monster" =>
      ~w(meta ac initiative hp speed skills vulnerabilities resistances immunities gear senses languages cr source variant_rule),
    "npc" =>
      ~w(meta ac initiative hp speed skills vulnerabilities resistances immunities gear senses languages cr source variant_rule),
    # PNJ nommé qui reprend le profil d'un monstre (« Braeca », soldat).
    "minor_npc" =>
      ~w(meta ac initiative hp speed skills vulnerabilities resistances immunities gear senses languages cr source variant_rule),
    # Personnage d'un joueur : son pion (jeton, toujours créé) et sa fiche,
    # facultative à l'impression.
    "player" =>
      ~w(meta ac initiative hp speed skills vulnerabilities resistances immunities gear senses languages source),
    "spell" => ~w(meta casting_time range components duration text higher_levels source),
    "item" => ~w(meta text source),
    # Tableau de référence du livre (liste de sorts de domaine, table de rencontres…).
    "table" => ~w(meta text source)
  }

  @abilities ~w(for dex con int sag cha)

  @section_titles [
    "Traits",
    "Actions",
    "Actions bonus",
    "Réactions",
    "Actions légendaires",
    "Actions de repaire"
  ]

  schema "cards" do
    field :kind, :string
    field :name, :string
    field :data, :map, default: %{}
    field :source_url, :string
    field :image_path, :string
    field :image_content_type, :string
    field :image_fit, :string, default: "cover"
    field :image_credit, :string
    field :image_source_url, :string
    field :image_focus, :map
    # Dos générique (type de carte) même avec une illustration.
    field :plain_back, :boolean, default: false
    # Cartes « tableau de référence » citées par cette carte.
    field :table_ids, {:array, :integer}, default: []
    # PNJ mineur : la fiche de monstre dont il reprend le profil.
    belongs_to :base_card, __MODULE__

    belongs_to :user, AtelierMj.Accounts.User

    timestamps(type: :utc_datetime)
  end

  def kinds, do: @kinds

  # Les sorts restent lisibles (anciennes cartes) mais ne se créent plus.
  def kind_options,
    do: [
      {"Monstre", "monster"},
      {"PNJ", "npc"},
      {"PNJ mineur", "minor_npc"},
      {"Joueur", "player"},
      {"Objet magique", "item"},
      {"Tableau de référence", "table"}
    ]

  @doc "Les PNJ utilisent la mise en page d'un monstre."
  def stat_block?(kind), do: kind in ["monster", "npc", "minor_npc", "player"]

  @doc """
  Monstre, PNJ ou joueur dont la carte ne montre pas d'illustration : aucune,
  ou celle de son profil, cachée par un dos uniforme (PNJ mineur).
  """
  def missing_image?(%{kind: kind} = card) do
    stat_block?(kind) and (is_nil(card.image_path) or card.plain_back == true)
  end

  def kind_label("monster"), do: "Monstre"
  def kind_label("npc"), do: "PNJ"
  def kind_label("minor_npc"), do: "PNJ mineur"
  def kind_label("player"), do: "Joueur"
  def kind_label("event"), do: "Point d'intérêt"
  def kind_label("gm"), do: "Aide du MJ"
  def kind_label("spell"), do: "Sort"
  def kind_label("item"), do: "Objet magique"
  def kind_label("table"), do: "Tableau de référence"
  def kind_label(_), do: "Carte"

  def fields(kind), do: Map.fetch!(@fields, kind)
  def abilities, do: @abilities
  def section_titles, do: @section_titles

  def image_changeset(card, attrs),
    do:
      cast(card, attrs, [
        :image_path,
        :image_content_type,
        :image_credit,
        :image_source_url,
        :image_focus
      ])

  def changeset(card, attrs) do
    card
    |> cast(attrs, [:kind, :name, :source_url, :image_fit, :plain_back])
    |> validate_required([:kind, :name], message: "obligatoire")
    |> validate_inclusion(:kind, @kinds)
    |> validate_length(:name, max: 160)
    |> validate_length(:source_url, max: 500)
    |> validate_inclusion(:image_fit, ~w(cover contain))
    |> put_data(attrs)
  end

  # Ne garde que les champs connus du type, en texte, plus les caractéristiques
  # et sections pour les monstres.
  defp put_data(changeset, attrs) do
    kind = get_field(changeset, :kind)
    raw = attrs[:data] || attrs["data"]

    cond do
      kind not in @kinds or is_nil(raw) ->
        changeset

      true ->
        put_change(changeset, :data, normalize(kind, raw))
    end
  end

  @doc "Nettoie un contenu de carte : champs du type uniquement, valeurs texte."
  def normalize(kind, raw) when is_map(raw) do
    base =
      for field <- fields(kind), into: %{} do
        {field, text(raw[field] || raw[String.to_atom(field)])}
      end

    if stat_block?(kind) do
      base
      |> Map.put("abilities", normalize_abilities(raw["abilities"] || raw[:abilities] || %{}))
      |> Map.put("sections", normalize_sections(raw["sections"] || raw[:sections] || []))
      |> Map.put("notes", normalize_notes(raw["notes"] || raw[:notes] || []))
    else
      base
    end
  end

  # Ce que le livre dit du personnage : `[%{"page", "text"}]`, pour le MJ
  # (jamais imprimé). Une note se retire par son bouton, même vide.
  defp normalize_notes(notes) when is_map(notes) do
    notes
    |> Enum.sort_by(fn {k, _} -> String.to_integer(to_string(k)) end)
    |> Enum.map(&elem(&1, 1))
    |> normalize_notes()
  end

  defp normalize_notes(notes) when is_list(notes) do
    for n <- notes, is_map(n) do
      %{"page" => text(n["page"] || n[:page]), "text" => text(n["text"] || n[:text])}
      |> then(fn note ->
        case n["source"] || n[:source] do
          s when is_binary(s) and s != "" -> Map.put(note, "source", s)
          _ -> note
        end
      end)
    end
  end

  defp normalize_notes(_), do: []

  defp normalize_abilities(abilities) when is_map(abilities) do
    for key <- @abilities, into: %{} do
      a = abilities[key] || abilities[String.to_atom(key)] || %{}

      {key,
       %{
         "score" => text(a["score"] || a[:score]),
         "mod" => text(a["mod"] || a[:mod]),
         "save" => text(a["save"] || a[:save])
       }}
    end
  end

  defp normalize_abilities(_), do: normalize_abilities(%{})

  defp normalize_sections(sections) when is_map(sections) do
    # Formulaire : %{"0" => %{...}, "1" => %{...}}
    sections
    |> Enum.sort_by(fn {k, _} -> String.to_integer(to_string(k)) end)
    |> Enum.map(&elem(&1, 1))
    |> normalize_sections()
  end

  defp normalize_sections(sections) when is_list(sections) do
    sections
    |> Enum.map(fn s ->
      %{"title" => text(s["title"] || s[:title]), "text" => text(s["text"] || s[:text])}
    end)
    |> Enum.reject(&(&1["title"] == "" and &1["text"] == ""))
  end

  defp normalize_sections(_), do: []

  defp text(nil), do: ""
  defp text(v) when is_binary(v), do: v |> String.replace("\r\n", "\n") |> String.trim()
  defp text(v), do: v |> to_string() |> String.trim()
end
