defmodule AtelierMj.Printing.SheetLayout do
  @moduledoc """
  Place des jetons (dimensions en pouces) sur des pages, ligne par ligne.

  Algorithme « par étagères » : les jetons sont triés du plus haut au plus bas
  puis posés de gauche à droite ; une nouvelle ligne commence quand la largeur
  est atteinte, une nouvelle page quand la hauteur l'est. Les jetons trop grands
  pour la zone imprimable sont renvoyés dans `:too_large`.

  ## Recto verso

  Chaque entrée peut être marquée recto verso. Deux modes :

  - `"duplex"` : impression recto verso par l'imprimante. Chaque page recto est
    suivie d'une page verso où les jetons recto verso sont placés en miroir
    horizontal (retournement autour de l'axe vertical de la page : bord long en
    portrait, bord court en paysage). Les jetons recto verso sont placés en
    premier pour limiter le nombre de versos.
  - `"fold"` : jeton à plier. Le recto et le verso (retourné) sont empilés
    verticalement dans un seul bloc de hauteur double, avec une ligne de pliure.
  """

  alias AtelierMj.Printing.Paper

  defmodule Placement do
    @moduledoc """
    Jeton placé. `x`/`y` sont relatifs à la zone imprimable. `side` vaut `:front`
    ou `:back` ; `kind` vaut `:single` ou `:fold` (bloc de hauteur double) ;
    `double` indique un jeton recto verso ; `number` numérote les exemplaires d'un
    même jeton (1, 2, 3…), `nil` s'il n'y en a qu'un.
    """
    defstruct [
      :token,
      :x,
      :y,
      :width,
      :height,
      :number,
      side: :front,
      kind: :single,
      double: false
    ]
  end

  @eps 1.0e-9

  @doc """
  `entries` : liste de `{token, quantité}` ou `{token, quantité, recto_verso?}`.
  Chaque jeton expose `:id`, `:width_in` et `:height_in`.

  Retourne `%{pages: [%{front: [Placement], back: [Placement] | nil}], ...}`.
  """
  def layout(entries, paper, orientation, margin_in, gap_in, mode \\ "duplex") do
    {area_w, area_h} = Paper.printable_area(paper, orientation, margin_in)

    units =
      entries
      |> Enum.flat_map(fn entry ->
        {token, qty, double?} = normalize(entry)
        List.duplicate(unit(token, double?, mode), max(qty, 0))
      end)
      |> number_copies()

    {fits, too_large} =
      Enum.split_with(units, fn u -> u.w <= area_w + @eps and u.h <= area_h + @eps end)

    fronts =
      fits
      |> Enum.sort_by(&{if(&1.double, do: 0, else: 1), -&1.h, -&1.w})
      |> place(area_w, area_h, gap_in)

    any_duplex? = mode == "duplex" and Enum.any?(fits, & &1.double)

    pages =
      Enum.map(fronts, fn front ->
        %{front: front, back: if(any_duplex?, do: mirror(front, area_w))}
      end)

    %{
      pages: pages,
      too_large: too_large |> Enum.map(& &1.token) |> Enum.uniq_by(& &1.id),
      page_size: Paper.dimensions(paper, orientation),
      margin: margin_in,
      mode: mode,
      duplex: any_duplex?
    }
  end

  @doc "Nombre de feuilles de papier nécessaires."
  def sheet_count(%{pages: pages}), do: length(pages)

  defp normalize({token, qty}), do: {token, qty, false}
  defp normalize({token, qty, double?}), do: {token, qty, double? == true}

  # Exemplaires d'un même jeton de la planche numérotés 1, 2, 3… pour
  # les distinguer sur la table : « le soldat 3 est blessé ».
  defp number_copies(units) do
    totals = Enum.frequencies_by(units, & &1.token.id)

    {numbered, _} =
      Enum.map_reduce(units, %{}, fn u, seen ->
        n = Map.get(seen, u.token.id, 0) + 1
        number = if totals[u.token.id] > 1, do: n
        {Map.put(u, :number, number), Map.put(seen, u.token.id, n)}
      end)

    numbered
  end

  defp unit(token, true, "fold"),
    do: %{token: token, double: true, fold: true, w: token.width_in, h: 2 * token.height_in}

  defp unit(token, double?, _mode),
    do: %{token: token, double: double?, fold: false, w: token.width_in, h: token.height_in}

  # Versos : seuls les jetons recto verso, en miroir horizontal.
  defp mirror(front, area_w) do
    for %Placement{kind: :single, double: true} = p <- front do
      %Placement{p | x: area_w - p.x - p.width, side: :back}
    end
  end

  defp place([], _w, _h, _gap), do: []

  defp place(units, area_w, area_h, gap) do
    init = %{pages: [], current: [], x: 0.0, y: 0.0, row_h: 0.0}

    state =
      Enum.reduce(units, init, fn u, st ->
        st =
          if st.x > 0 and st.x + u.w > area_w + @eps,
            do: %{st | x: 0.0, y: st.y + st.row_h + gap, row_h: 0.0},
            else: st

        st =
          if st.y > 0 and st.y + u.h > area_h + @eps,
            do: %{
              st
              | pages: [Enum.reverse(st.current) | st.pages],
                current: [],
                x: 0.0,
                y: 0.0,
                row_h: 0.0
            },
            else: st

        placement = %Placement{
          token: u.token,
          double: u.double,
          x: st.x,
          y: st.y,
          width: u.token.width_in,
          height: u.token.height_in,
          number: u.number,
          kind: if(u.fold, do: :fold, else: :single)
        }

        %{
          st
          | current: [placement | st.current],
            x: st.x + u.w + gap,
            row_h: max(st.row_h, u.h)
        }
      end)

    Enum.reverse([Enum.reverse(state.current) | state.pages])
  end
end
