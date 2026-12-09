defmodule AtelierMj.Printing.SheetLayout do
  @moduledoc """
  Place des jetons (dimensions en pouces) sur des pages, ligne par ligne.

  Algorithme « par étagères » : les jetons sont triés du plus haut au plus bas
  puis posés de gauche à droite ; une nouvelle ligne commence quand la largeur
  est atteinte, une nouvelle page quand la hauteur l'est. Les jetons trop grands
  pour la zone imprimable sont renvoyés dans `:too_large`.
  """

  alias AtelierMj.Printing.Paper

  defmodule Placement do
    @moduledoc false
    defstruct [:token, :x, :y, :width, :height]
  end

  @doc """
  `entries` est une liste de `{token, quantité}` ; chaque jeton doit exposer
  `:width_in` et `:height_in`.
  """
  def layout(entries, paper, orientation, margin_in, gap_in) do
    {area_w, area_h} = Paper.printable_area(paper, orientation, margin_in)

    {fits, too_large} =
      entries
      |> Enum.flat_map(fn {token, qty} -> List.duplicate(token, max(qty, 0)) end)
      |> Enum.split_with(fn t ->
        t.width_in <= area_w + 1.0e-9 and t.height_in <= area_h + 1.0e-9
      end)

    pages =
      fits
      |> Enum.sort_by(&{-&1.height_in, -&1.width_in})
      |> place(area_w, area_h, gap_in)

    %{
      pages: pages,
      too_large: Enum.uniq_by(too_large, & &1.id),
      page_size: Paper.dimensions(paper, orientation),
      margin: margin_in
    }
  end

  defp place([], _w, _h, _gap), do: []

  defp place(tokens, area_w, area_h, gap) do
    init = %{pages: [], current: [], x: 0.0, y: 0.0, row_h: 0.0}

    state =
      Enum.reduce(tokens, init, fn t, st ->
        st =
          if st.x > 0 and st.x + t.width_in > area_w + 1.0e-9,
            do: %{st | x: 0.0, y: st.y + st.row_h + gap, row_h: 0.0},
            else: st

        st =
          if st.y > 0 and st.y + t.height_in > area_h + 1.0e-9,
            do: %{
              st
              | pages: [Enum.reverse(st.current) | st.pages],
                current: [],
                x: 0.0,
                y: 0.0,
                row_h: 0.0
            },
            else: st

        placement = %Placement{token: t, x: st.x, y: st.y, width: t.width_in, height: t.height_in}

        %{
          st
          | current: [placement | st.current],
            x: st.x + t.width_in + gap,
            row_h: max(st.row_h, t.height_in)
        }
      end)

    Enum.reverse([Enum.reverse(state.current) | state.pages])
  end
end
