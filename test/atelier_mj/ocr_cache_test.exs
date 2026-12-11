defmodule AtelierMj.Campaigns.OcrCacheTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Campaigns.{OcrCache, PdfExtractor}

  @moduletag :tmp_dir

  test "l'OCR d'un livre est relu tel quel au deuxième import", %{tmp_dir: tmp} do
    pdf = Path.join(tmp, "livre-#{System.unique_integer([:positive])}.pdf")
    File.write!(pdf, "%PDF-1.4 livre #{System.unique_integer()}")
    first = Path.join(tmp, "import-1")
    File.mkdir_p!(first)
    File.write!(Path.join(first, "p3-map.png"), "png")

    lines = [%PdfExtractor.Line{page: 3, x: 1, y: 2, h: 20, text: "A1. LE PORTIQUE"}]
    images = [%PdfExtractor.Image{key: "p3-map", page: 3, path: Path.join(first, "p3-map.png")}]

    assert OcrCache.fetch(pdf, Path.join(tmp, "import-0")) == :miss
    assert :ok = OcrCache.store(pdf, lines, images, 1)

    second = Path.join(tmp, "import-2")
    assert {:ok, ^lines, [img], 1} = OcrCache.fetch(pdf, second)
    assert img.path == Path.join(second, "p3-map.png")
    assert File.read!(img.path) == "png"

    # Un autre PDF : pas de cache.
    other = Path.join(tmp, "autre.pdf")
    File.write!(other, "%PDF-1.4 autre #{System.unique_integer()}")
    assert OcrCache.fetch(other, second) == :miss
  end
end
