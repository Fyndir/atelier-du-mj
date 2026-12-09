# Génère les images utilisées par les tests de bout en bout.
#
#   elixir e2e/fixtures/generate.exs
#
# - grid-map.png    : carte de donjon avec grille de 70 px (décalée de 23 / 41 px)
# - no-grid-map.png : illustration sans grille (calibrage manuel)
# - painted-map.png : grille pâle limitée aux sols, comme une carte illustrée
# - token-*.png     : visuels de jetons

defmodule Fixture do
  def png(w, h, fun) do
    raw =
      for y <- 0..(h - 1), into: <<>> do
        row = for x <- 0..(w - 1), into: <<>>, do: <<clamp(fun.(x, y))>>
        <<0, row::binary>>
      end

    <<0x89, "PNG", 0x0D, 0x0A, 0x1A, 0x0A>> <>
      chunk("IHDR", <<w::32, h::32, 8, 0, 0, 0, 0>>) <>
      chunk("IDAT", :zlib.compress(raw)) <> chunk("IEND", <<>>)
  end

  defp chunk(type, data), do: <<byte_size(data)::32, type::binary, data::binary, :erlang.crc32(type <> data)::32>>
  defp clamp(v), do: v |> round() |> max(0) |> min(255)

  # Bruit pseudo-aléatoire déterministe.
  def noise(x, y), do: :erlang.phash2({x, y}, 23) - 11
end

dir = Path.dirname(__ENV__.file)

# Salles (rectangles en cases) dessinées en sombre sur un fond clair.
rooms = [{1, 1, 6, 4}, {9, 2, 5, 6}, {2, 7, 4, 5}, {7, 10, 9, 3}]
cell = 70
{ox, oy} = {23, 41}

in_room? = fn x, y ->
  Enum.any?(rooms, fn {cx, cy, cw, ch} ->
    x >= ox + cx * cell and x < ox + (cx + cw) * cell and y >= oy + cy * cell and y < oy + (cy + ch) * cell
  end)
end

grid =
  Fixture.png(1260, 980, fn x, y ->
    on_line = rem(x - ox + 10 * cell, cell) in [0, 1] or rem(y - oy + 10 * cell, cell) in [0, 1]

    cond do
      on_line -> 70
      in_room?.(x, y) -> 225 + Fixture.noise(x, y)
      true -> 120 + Fixture.noise(x, y) * 2
    end
  end)

File.write!(Path.join(dir, "grid-map.png"), grid)

no_grid =
  Fixture.png(900, 700, fn x, y ->
    d = :math.sqrt(:math.pow(x - 450, 2) + :math.pow(y - 350, 2))
    blob = if :math.sin(x / 37) * :math.cos(y / 53) > 0.6, do: -60, else: 0
    180 - d / 6 + blob + Fixture.noise(x, y)
  end)

File.write!(Path.join(dir, "no-grid-map.png"), no_grid)

# Carte « illustrée » : grille pâle (contraste ~12) tracée seulement sur les sols,
# contours épais et irréguliers, fond texturé. Cases de 24 px, grille décalée de 9 / 5 px.
{c2, ox2, oy2} = {24, 9, 5}
caves = [{150, 130, 110}, {400, 200, 140}, {260, 420, 120}, {520, 470, 90}]

dist = fn x, y ->
  caves |> Enum.map(fn {cx, cy, r} -> :math.sqrt(:math.pow(x - cx, 2) + :math.pow(y - cy, 2)) - r end) |> Enum.min()
end

painted =
  Fixture.png(640, 600, fn x, y ->
    d = dist.(x, y) + 8 * :math.sin(x / 11) * :math.cos(y / 13)
    on_line = rem(x - ox2 + 100 * c2, c2) == 0 or rem(y - oy2 + 100 * c2, c2) == 0

    cond do
      d < -4 and on_line -> 160 + Fixture.noise(x, y) / 2
      d < -4 -> 172 + Fixture.noise(x, y) / 2
      d < 4 -> 30
      true -> 95 + 25 * :math.sin(x / 47 + y / 31) + Fixture.noise(x, y)
    end
  end)

File.write!(Path.join(dir, "painted-map.png"), painted)

for {name, shade} <- [{"goblin", 90}, {"dragon", 160}] do
  token =
    Fixture.png(128, 128, fn x, y ->
      if :math.sqrt(:math.pow(x - 64, 2) + :math.pow(y - 64, 2)) < 50, do: shade, else: 240
    end)

  File.write!(Path.join(dir, "token-#{name}.png"), token)
end

IO.puts("Images générées dans #{dir}")
