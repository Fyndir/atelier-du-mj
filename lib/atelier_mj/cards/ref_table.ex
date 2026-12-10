defmodule AtelierMj.Cards.RefTable do
  @moduledoc """
  Texte d'une carte « tableau de référence » : une ligne par rangée, cellules
  séparées par « | » (« 14 | la Lance | Vos valeurs… »). Une rangée plus courte
  que les autres (clé illisible à l'import) est alignée sur les dernières
  colonnes ; une ligne sans « | » dans un tableau devient la dernière cellule.
  """

  @doc "Rangées de même longueur et nombre de colonnes (0 : texte sans tableau)."
  def rows(text) do
    lines =
      (text || "")
      |> String.split(~r/\n+/u, trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.map(fn line -> line |> String.split("|") |> Enum.map(&String.trim/1) end)

    ncol =
      if Enum.any?(lines, &(length(&1) > 1)),
        do: lines |> Enum.map(&length/1) |> Enum.max(),
        else: 0

    rows =
      if ncol == 0,
        do: lines,
        else: Enum.map(lines, &(List.duplicate("", ncol - length(&1)) ++ &1))

    {rows, ncol}
  end

  @doc """
  Largeur de chaque colonne en %, selon son texte le plus long (racine carrée :
  la colonne des effets ne mange pas celle des noms), 8 % au moins.
  """
  def widths(rows, ncol) do
    longest =
      for k <- 0..(ncol - 1)//1 do
        rows
        |> Enum.map(&String.length(Enum.at(&1, k) || ""))
        |> Enum.max(fn -> 1 end)
        |> max(3)
        |> :math.sqrt()
      end

    total = max(Enum.sum(longest), 1)
    Enum.map(longest, &Float.round(max(&1 / total * 100, 8.0), 1))
  end
end
