defmodule AtelierMjWeb.TokenRing do
  @moduledoc """
  Anneau à frise grecque posé sur le recto des jetons ronds, à l'écran comme à
  l'impression. Dessin vectoriel (`priv/static/images/token-ring.svg`) : net à
  toutes les tailles de jeton.

  Le parent doit être positionné (`position: relative` ou `absolute`) et avoir la
  taille du jeton, fond perdu compris ; `inset` est la marge entre ce bord et
  l'anneau (le fond perdu moins un léger débord, pour qu'aucun liseré de
  l'image n'apparaisse si la découpe tombe un peu à côté).
  """
  use Phoenix.Component

  # L'image se loge dans le trou de l'anneau (76 % de son diamètre), un peu
  # dessous pour qu'aucun blanc ne paraisse : le cadrage (visage) reste visible.
  @photo 0.80

  @doc "Le jeton reçoit-il l'anneau sur cette face ?"
  def ringed?(%{shape: "circle"}, side) when side in [:front, nil], do: true
  def ringed?(_, _), do: false

  @doc """
  Place de l'image d'un jeton à anneau dans son cadre (style CSS), `nil` sans
  anneau. `inset` : la même marge que celle de l'anneau.
  """
  def photo_style(token, side, inset \\ "0px") do
    if ringed?(token, side) do
      m = (1 - @photo) / 2

      "position: absolute; left: calc(#{inset} + (100% - 2 * #{inset}) * #{m}); " <>
        "top: calc(#{inset} + (100% - 2 * #{inset}) * #{m}); " <>
        "width: calc((100% - 2 * #{inset}) * #{@photo}); height: calc((100% - 2 * #{inset}) * #{@photo}); " <>
        "border-radius: 50%"
    end
  end

  @doc "Même chose pour une image placée en pixels (`{x, y, largeur, hauteur}`)."
  def photo_box(token, side, {x, y, w, h} = box) do
    if ringed?(token, side) do
      m = (1 - @photo) / 2
      {x + w * m, y + h * m, w * @photo, h * @photo}
    else
      box
    end
  end

  attr :token, :map, required: true
  attr :side, :atom, default: :front
  attr :inset, :string, default: "0px"
  attr :style, :string, default: nil, doc: "position et taille, si le parent ne les donne pas"

  def ring(assigns) do
    ~H"""
    <img
      :if={ringed?(@token, @side)}
      src="/images/token-ring.svg"
      alt=""
      aria-hidden="true"
      class="token-ring"
      style={
        @style ||
          "position: absolute; left: #{@inset}; top: #{@inset}; width: calc(100% - 2 * #{@inset}); height: calc(100% - 2 * #{@inset}); pointer-events: none; object-fit: fill; transform: none;"
      }
    />
    """
  end
end
