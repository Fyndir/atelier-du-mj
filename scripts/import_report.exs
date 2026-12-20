# Rapport complet d'un import du livre, pour l'évaluer à chaque changement de
# l'analyse : donjons, niveaux, plans, points d'intérêt, créatures et leurs
# lieux, cartes d'ensemble ; puis un contrôle indépendant des créatures.
#
#   mix run --no-start scripts/import_report.exs DOSSIER
#
# DOSSIER (hors dépôt : il contient le texte du livre) :
#   ocr.bin       lignes OCR, :erlang.term_to_binary({lignes, _, _})
#   images.json   images de l'import (clé, page, taille, rôle, légende)
#   source.pdf    le livre (sommaire) : il faut mutool (mupdf-tools), sinon
#                 le sommaire est vide et le découpage diffère de l'import réel
#   creatures.txt, items.txt   noms AideDD (2024 puis 2014), un par ligne
# Écrit DOSSIER/report.txt et DOSSIER/audit.txt ; comparer avec la référence :
#   diff DOSSIER/reference.txt DOSSIER/report.txt
alias AtelierMj.Campaigns.{Analyzer, PdfExtractor}

[dir] = System.argv()
file = &Path.join(dir, &1)
{lines, _, _} = :erlang.binary_to_term(File.read!(file.("ocr.bin")))

images =
  file.("images.json")
  |> File.read!()
  |> Jason.decode!()
  |> Enum.map(fn i ->
    PdfExtractor.Image
    |> struct(Map.new(i, fn {k, v} -> {String.to_atom(k), v} end))
    |> Map.put(:readings, i["readings"] || [])
  end)

names = file.("creatures.txt") |> File.read!() |> String.split("\n", trim: true)
items = file.("items.txt") |> File.read!() |> String.split("\n", trim: true)

a =
  Analyzer.analyze(lines, images,
    creature_names: names,
    item_names: items,
    outline: PdfExtractor.outline(file.("source.pdf")),
    page_offset: 1
  )

report =
  [
    for d <- a["dungeons"] do
      [
        "## #{d["name"]} (p. #{Enum.join(d["pages"], "-")})",
        for l <- d["levels"] do
          [
            "  # #{l["name"]} | plan #{l["map"] || "-"}",
            for(e <- l["events"] || [], do: "    E #{e["code"]}. #{e["name"]}#{if e["x"], do: " *"}"),
            for(c <- l["creatures"], do: "    C #{c["name"]} x#{c["count"]} @ #{c["location"]}#{if c["named"], do: " (#{c["named"]})"}"),
            for(i <- l["items"] || [], do: "    I #{i["name"]}")
          ]
        end
      ]
    end,
    "## Cartes d'ensemble",
    for(o <- a["overviews"], do: "  O #{o["image"]} p#{o["page"]} #{o["name"]}"),
    "## Portraits légendés",
    for({name, key} <- Enum.sort(a["portraits"]), do: "  P #{name} #{key}"),
    "## Fiches hors donjon : #{length(a["loose"]["statblocks"])}"
  ]
  |> List.flatten()
  |> Enum.join("\n")

File.write!(file.("report.txt"), report <> "\n")

# --- Contrôle indépendant : noms de créatures connus dans le texte de chaque lieu ---
plain = fn s ->
  s |> String.normalize(:nfd) |> String.replace(~r/\p{Mn}/u, "") |> String.downcase()
end

stem = fn s ->
  s
  |> plain.()
  |> String.replace(~r/[^a-z0-9]+/, " ")
  |> String.replace(~r/aux\b/, "al")
  |> String.replace(~r/(s|x)\b/, "")
  |> String.trim()
end

count = "(?:un|une|deux|trois|quatre|cinq|six|sept|huit|neuf|dix|onze|douze|vingt|\\d{1,2})"
known = Enum.uniq(names ++ Enum.map(a["statblocks"], & &1["name"]))
known_stems = for n <- known, String.length(n) >= 4, do: {n, stem.(n)}

snippet = fn text, n ->
  words = n |> stem.() |> String.split() |> hd()
  t = text || ""

  case :binary.match(plain.(t), String.slice(words, 0, 6)) do
    {pos, _} -> t |> String.slice(max(pos - 60, 0), 130) |> String.replace("\n", " ")
    :nomatch -> ""
  end
end

audit =
  for d <- a["dungeons"], l <- d["levels"], e <- l["events"] || [] do
    loc = "#{e["code"]}. #{e["name"]}"
    text = " " <> stem.(e["text"] || "") <> " "
    detected = for c <- l["creatures"], String.contains?(c["location"] || "", loc), do: c["name"]

    # a) détectée, mais son nom n'est pas dans le texte du lieu
    absent =
      for n <- detected, not String.contains?(text, " " <> stem.(n)), do: "  ? détectée sans mention : #{n}"

    # b) citée dans le lieu, pas détectée (les plus longs noms d'abord)
    cited =
      known_stems
      |> Enum.filter(fn {_, s} ->
        Regex.match?(~r/ #{count} (?:[a-z]+ ){0,2}#{Regex.escape(s)} /, text)
      end)
      |> Enum.map(&elem(&1, 0))

    missing =
      for n <- cited,
          not Enum.any?(detected, &(stem.(&1) == stem.(n) or String.contains?(stem.(&1), stem.(n)))),
          do: "  ? citée non détectée : #{n} — « #{snippet.(e["text"], n)} »"

    if absent ++ missing == [], do: [], else: ["#{d["name"]} | #{loc}" | absent ++ missing]
  end
  |> List.flatten()
  |> Enum.join("\n")

File.write!(file.("audit.txt"), audit <> "\n")
IO.puts("report.txt et audit.txt écrits dans #{dir}")
