defmodule AtelierMj.Maps.DungeonMap do
  use Ecto.Schema
  import Ecto.Changeset

  alias AtelierMj.Printing.Paper

  schema "dungeon_maps" do
    field :name, :string
    field :image_path, :string
    field :content_type, :string
    field :width_px, :integer
    field :height_px, :integer
    field :cell_w_px, :float
    field :cell_h_px, :float
    field :offset_x, :float, default: 0.0
    field :offset_y, :float, default: 0.0
    field :calibration_source, :string
    field :cell_size_in, :float, default: 1.0
    field :paper, :string, default: "a4"
    field :orientation, :string, default: "portrait"
    field :margin_in, :float, default: 0.25
    field :full_page, :boolean, default: true
    field :clean_requested, :boolean, default: false
    field :original_image_path, :string
    field :original_content_type, :string
    field :upscaled_from_path, :string
    field :upscaled_from_content_type, :string
    field :upscale_status, :string
    # Tuiles décochées au calibrage : pas imprimées par défaut.
    field :excluded_tiles, {:array, :string}, default: []
    field :gridless, :boolean, default: false
    # Plateau commandé : colonnes et lignes de cases écartées.
    field :board_skip_cols, {:array, :integer}, default: []
    field :board_skip_rows, {:array, :integer}, default: []
    # Image redressée (grille inclinée) : angle appliqué (degrés, sens horaire) et
    # taille de l'image d'origine.
    field :rotation_deg, :float, default: 0.0
    field :original_width_px, :integer
    field :original_height_px, :integer

    belongs_to :user, AtelierMj.Accounts.User

    timestamps(type: :utc_datetime)
  end

  def create_changeset(map, attrs) do
    map
    |> cast(attrs, [:name, :image_path, :content_type, :width_px, :height_px, :clean_requested])
    |> validate_required([:name, :image_path, :content_type, :width_px, :height_px])
    |> validate_length(:name, max: 120)
  end

  @doc "Nouveau nom de la map."
  def rename_changeset(map, name) do
    map
    |> cast(%{name: String.trim(name || "")}, [:name])
    |> validate_required([:name])
    |> validate_length(:name, max: 120)
  end

  @doc "Calibrage de la grille (automatique ou manuel)."
  def calibration_changeset(map, attrs) do
    map
    |> cast(attrs, [:cell_w_px, :cell_h_px, :offset_x, :offset_y, :calibration_source])
    |> validate_required([:cell_w_px, :cell_h_px], message: "obligatoire")
    |> validate_number(:cell_w_px, greater_than_or_equal_to: 4, message: "trop petite (≥ 4 px)")
    |> validate_number(:cell_h_px, greater_than_or_equal_to: 4, message: "trop petite (≥ 4 px)")
    |> validate_inclusion(:calibration_source, ["auto", "manual"])
    |> reset_excluded_tiles([:cell_w_px, :cell_h_px, :offset_x, :offset_y])
    |> reset_board()
  end

  @doc "Map sans grille : pas de calibrage, impression de l'image entière."
  def gridless_changeset(map, gridless) do
    map |> change(gridless: gridless) |> reset_excluded_tiles([:gridless]) |> reset_board()
  end

  @doc "Tuiles à ne pas imprimer (libellés du découpage actuel)."
  def tiles_changeset(map, excluded) do
    change(map, excluded_tiles: excluded |> Enum.uniq() |> Enum.sort())
  end

  # Le découpage change (grille, échelle, papier, marges) : les libellés ne
  # désignent plus les mêmes morceaux de map, le choix des tuiles repart à zéro.
  defp reset_excluded_tiles(changeset, fields) do
    if Enum.any?(fields, &Map.has_key?(changeset.changes, &1)),
      do: put_change(changeset, :excluded_tiles, []),
      else: changeset
  end

  # La grille change : les numéros de colonnes et de lignes aussi.
  defp reset_board(changeset) do
    if Enum.any?(
         [:cell_w_px, :cell_h_px, :offset_x, :offset_y, :gridless],
         &Map.has_key?(changeset.changes, &1)
       ),
       do: changeset |> put_change(:board_skip_cols, []) |> put_change(:board_skip_rows, []),
       else: changeset
  end

  @doc "Colonnes et lignes écartées du plateau commandé."
  def board_changeset(map, cols, rows) do
    change(map,
      board_skip_cols: cols |> Enum.uniq() |> Enum.sort(),
      board_skip_rows: rows |> Enum.uniq() |> Enum.sort()
    )
  end

  @doc "Paramètres d'impression."
  def print_changeset(map, attrs) do
    map
    |> cast(attrs, [:name, :cell_size_in, :paper, :orientation, :margin_in, :full_page])
    |> validate_required([:name, :cell_size_in, :paper, :orientation, :margin_in])
    |> validate_length(:name, max: 120)
    |> validate_number(:cell_size_in, greater_than_or_equal_to: 0.25, less_than_or_equal_to: 4)
    |> validate_number(:margin_in, greater_than_or_equal_to: 0, less_than_or_equal_to: 1.5)
    |> validate_inclusion(:paper, Paper.keys())
    |> validate_inclusion(:orientation, Paper.orientations())
    |> reset_excluded_tiles([:cell_size_in, :paper, :orientation, :margin_in, :full_page])
  end

  @doc "Remplacement de l'image (nettoyage des textes ou retour à l'original)."
  def image_changeset(map, attrs) do
    cast(map, attrs, [
      :image_path,
      :content_type,
      :original_image_path,
      :original_content_type,
      :clean_requested
    ])
  end

  @doc "Image redressée : nouvelle taille, calibrage à refaire."
  def straighten_changeset(map, attrs) do
    map
    |> cast(attrs, [
      :image_path,
      :content_type,
      :original_image_path,
      :original_content_type,
      :original_width_px,
      :original_height_px,
      :width_px,
      :height_px,
      :rotation_deg,
      :cell_w_px,
      :cell_h_px,
      :offset_x,
      :offset_y,
      :calibration_source
    ])
    |> reset_excluded_tiles([:width_px, :height_px])
    |> reset_board()
  end

  # Taille d'origine gardée : l'image a été tournée (même revenue à 0°).
  def straightened?(%__MODULE__{original_width_px: ow}), do: is_integer(ow)

  def cleaned?(%__MODULE__{original_image_path: path}), do: is_binary(path)
  def upscaled?(%__MODULE__{upscaled_from_path: path}), do: is_binary(path)

  @doc "Changement d'image par l'agrandissement IA : dimensions et calibrage suivent."
  def upscale_changeset(map, attrs) do
    cast(map, attrs, [
      :image_path,
      :content_type,
      :upscaled_from_path,
      :upscaled_from_content_type,
      :upscale_status,
      :width_px,
      :height_px,
      :cell_w_px,
      :cell_h_px,
      :offset_x,
      :offset_y
    ])
  end

  def calibrated?(%__MODULE__{gridless: true}), do: false
  def calibrated?(%__MODULE__{cell_w_px: w, cell_h_px: h}), do: is_number(w) and is_number(h)

  @doc "Prête à imprimer : calibrée, ou sans grille."
  def printable?(%__MODULE__{gridless: true}), do: true
  def printable?(map), do: calibrated?(map)
end
