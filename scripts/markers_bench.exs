# Banc d'essai de la lecture des numéros sur les plans (priv/vision/markers.py) :
# pour chaque niveau d'un import, numéros attendus (lieux du niveau), lus, et
# lus en trop. À lancer dans l'application (les plans sont dans son dossier) :
#
#   bin/atelier_mj rpc 'Code.eval_file("scripts/markers_bench.exs")'
#
# Variables : IMPORT (identifiant de l'import, 1 par défaut), MARKERS (autre
# version du script à comparer).
alias AtelierMj.Campaigns.PdfImport

import = AtelierMj.Repo.get!(PdfImport, String.to_integer(System.get_env("IMPORT", "1")))
python = "/opt/faces/venv/bin/python"
dir = Path.join(AtelierMj.Storage.root(), import.dir)
script = System.get_env("MARKERS") || Application.app_dir(:atelier_mj, "priv/vision/markers.py")

rows =
  for d <- import.analysis["dungeons"],
      l <- d["levels"],
      l["map"],
      events = l["events"] || [],
      events != [] do
    want =
      for e <- events, n = e["marker"] || List.first(Regex.run(~r/\d+$/, e["code"] || "") || []),
          uniq: true,
          do: to_string(n)

    {out, _} = System.cmd(python, [script, Path.join(dir, l["map"] <> ".png")])
    got = out |> Jason.decode!() |> Enum.map(&to_string(&1["n"])) |> Enum.uniq()
    hit = Enum.count(want, &(&1 in got))
    extra = Enum.count(got, &(&1 not in want))
    name = l["name"] |> String.slice(0, 40) |> String.pad_trailing(40)
    IO.puts("#{name} #{l["map"]}  attendus #{length(want)}  lus #{hit}  en trop #{extra}")
    {length(want), hit, extra}
  end

{want, hit, extra} =
  Enum.reduce(rows, {0, 0, 0}, fn {a, b, c}, {x, y, z} -> {x + a, y + b, z + c} end)

IO.puts("TOTAL  attendus #{want}  lus #{hit} (#{round(100 * hit / max(want, 1))} %)  en trop #{extra}")
