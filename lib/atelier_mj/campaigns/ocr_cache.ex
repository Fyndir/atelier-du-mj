defmodule AtelierMj.Campaigns.OcrCache do
  @moduledoc """
  OCR d'un livre gardé d'un import à l'autre : la lecture des pages (une
  vingtaine de minutes pour un livre entier) ne change pas tant que le PDF et
  le code de l'OCR restent les mêmes. Clé : empreinte du PDF et du module OCR.

  Le cache contient les lignes lues, les images découpées (PNG) et le décalage
  des numéros de page ; il sert aussi à évaluer l'analyse sur l'OCR exact d'un
  import (`scripts/import_report.exs`).
  """
  require Logger

  alias AtelierMj.Campaigns.Ocr
  alias AtelierMj.Storage

  @doc "Dossier du cache pour ce PDF."
  def dir(pdf), do: Path.join([Storage.root(), "ocr-cache", key(pdf)])

  defp key(pdf) do
    file =
      pdf
      |> File.stream!(65_536)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))

    code = Ocr.module_info(:md5)

    :crypto.hash_update(file, code)
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
    |> binary_part(0, 32)
  end

  @doc """
  OCR déjà fait : `{:ok, lignes, images, décalage}`, les images copiées dans
  `dir` (le dossier de l'import) ; `:miss` sinon.
  """
  def fetch(pdf, dir) do
    cache = dir(pdf)

    with {:ok, bin} <- File.read(Path.join(cache, "ocr.bin")),
         {lines, images, offset} <- :erlang.binary_to_term(bin) do
      File.mkdir_p!(dir)

      images =
        for img <- images do
          dest = Path.join(dir, Path.basename(img.path))
          File.cp!(Path.join(cache, Path.basename(img.path)), dest)
          %{img | path: dest}
        end

      {:ok, lines, images, offset}
    else
      _ -> :miss
    end
  rescue
    e ->
      Logger.warning("Cache OCR illisible : #{Exception.message(e)}")
      :miss
  end

  @doc "Garde l'OCR d'un import pour les suivants."
  def store(pdf, lines, images, offset) do
    cache = dir(pdf)
    File.mkdir_p!(cache)
    Enum.each(images, &File.cp!(&1.path, Path.join(cache, Path.basename(&1.path))))
    File.write!(Path.join(cache, "ocr.bin"), :erlang.term_to_binary({lines, images, offset}))
    :ok
  rescue
    e -> Logger.warning("Cache OCR non écrit : #{Exception.message(e)}")
  end
end
