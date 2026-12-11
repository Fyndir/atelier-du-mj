defmodule AtelierMj.Storage do
  @moduledoc """
  Stockage des images envoyées sur le disque local (volume Docker en production).

  Les fichiers sont rangés par utilisateur et renommés avec un identifiant
  aléatoire : le nom d'origine n'est jamais utilisé comme chemin.
  """
  require Logger

  alias AtelierMj.ImageInfo

  def root, do: Application.fetch_env!(:atelier_mj, :upload_dir)

  @doc """
  Copie un fichier temporaire dans le stockage après avoir vérifié que c'est
  bien une image. Retourne le chemin relatif et les informations de l'image.
  """
  def store_image(tmp_path, user_id, kind) when kind in [:maps, :tokens, :cards, :covers] do
    with {:ok, info} <- ImageInfo.read(tmp_path) do
      rel = Path.join([to_string(user_id), to_string(kind), random_name() <> "." <> info.ext])
      dest = Path.join(root(), rel)
      File.mkdir_p!(Path.dirname(dest))
      File.cp!(tmp_path, dest)
      {:ok, rel, info}
    end
  end

  @doc "Copie un fichier déjà stocké (ex. illustration de carte → jeton)."
  def copy(rel, user_id, kind) when kind in [:maps, :tokens, :cards, :covers] do
    with {:ok, src} <- absolute_path(rel) do
      new_rel =
        Path.join([to_string(user_id), to_string(kind), random_name() <> Path.extname(rel)])

      dest = Path.join(root(), new_rel)
      File.mkdir_p!(Path.dirname(dest))
      File.cp!(src, dest)
      {:ok, new_rel}
    end
  end

  @doc "Enregistre un fichier généré par l'application (jeton SVG…)."
  def store_generated(content, user_id, kind, ext) when kind in [:tokens, :cards] do
    rel = Path.join([to_string(user_id), to_string(kind), random_name() <> "." <> ext])
    dest = Path.join(root(), rel)
    File.mkdir_p!(Path.dirname(dest))
    File.write!(dest, content)
    {:ok, rel}
  end

  @doc "Chemin absolu d'un fichier stocké, en refusant toute sortie du dossier racine."
  def absolute_path(rel) do
    root = Path.expand(root())
    path = Path.expand(Path.join(root, rel))

    if String.starts_with?(path, root <> "/"), do: {:ok, path}, else: {:error, :invalid_path}
  end

  def delete(rel) do
    with {:ok, path} <- absolute_path(rel) do
      case File.rm(path) do
        :ok ->
          :ok

        {:error, :enoent} ->
          :ok

        {:error, reason} ->
          Logger.warning("Suppression impossible de #{rel} : #{inspect(reason)}")
      end
    end
  end

  @doc "Crée un dossier d'import et y copie le PDF (vérifié). Retourne le dossier relatif."
  def store_pdf(tmp_path, user_id) do
    with {:ok, <<"%PDF-", _::binary>>} <- read_head(tmp_path) do
      rel = Path.join([to_string(user_id), "imports", random_name()])
      dir = Path.join(root(), rel)
      File.mkdir_p!(dir)
      File.cp!(tmp_path, Path.join(dir, "source.pdf"))
      {:ok, rel}
    else
      _ -> {:error, :not_a_pdf}
    end
  end

  defp read_head(path) do
    case File.open(path, [:read, :binary]) do
      {:ok, io} ->
        head = IO.binread(io, 8)
        File.close(io)
        if is_binary(head), do: {:ok, head}, else: {:error, :empty}

      error ->
        error
    end
  end

  def delete_dir(rel) do
    with {:ok, path} <- absolute_path(rel), do: File.rm_rf(path)
    :ok
  end

  @doc "Supprime tous les fichiers d'un utilisateur."
  def delete_user_files(user_id) do
    with {:ok, dir} <- absolute_path(to_string(user_id)), do: File.rm_rf(dir)
    :ok
  end

  defp random_name, do: Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
end
