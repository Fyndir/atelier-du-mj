defmodule AtelierMj.SmallImages do
  @moduledoc """
  Agrandissement par IA (Real-ESRGAN, ×4) des illustrations trop petites pour
  l'impression : jetons sous 600 px (5 cm à 300 dpi) et dos de cartes sous
  750 px de petit côté (63 mm à 300 dpi). Le cadrage, en fractions, reste juste.
  Travail en tâche de fond ; l'avancement est diffusé sur `topic/1`.
  """
  require Logger

  alias AtelierMj.{Cards, ImageInfo, Repo, Storage, Tokens, Upscaler}
  alias AtelierMj.Cards.Card
  alias AtelierMj.Tokens.Token

  @token_min 600
  @card_min 750

  def topic(user_id), do: "small_images:#{user_id}"

  @doc "Petit côté de l'image en pixels, ou nil (SVG, fichier absent)."
  def short_side(nil), do: nil

  def short_side(rel) do
    with {:ok, abs} <- Storage.absolute_path(rel),
         {:ok, %{width: w, height: h}} when is_integer(w) <- ImageInfo.read(abs) do
      min(w, h)
    else
      _ -> nil
    end
  end

  def small_token?(%Token{content_type: "image/svg+xml"}), do: false
  def small_token?(%Token{image_path: p}), do: small?(short_side(p), @token_min)

  def small_card?(%Card{image_content_type: "image/svg+xml"}), do: false
  def small_card?(%Card{image_path: p}), do: small?(short_side(p), @card_min)

  defp small?(nil, _), do: false
  defp small?(side, min), do: side < min

  @doc """
  Agrandit en tâche de fond les petites illustrations des jetons et cartes de
  l'utilisateur. Diffuse `{:small_images, :progress, fait, total}` puis
  `{:small_images, :done, agrandies}`. `{:error, :unavailable}` sans Real-ESRGAN.
  """
  def upscale_all(user) do
    if Upscaler.available?() do
      tokens = user |> Tokens.list_tokens() |> Enum.filter(&small_token?/1)
      cards = user |> Cards.list_cards() |> Enum.filter(&(&1.image_path && small_card?(&1)))
      jobs = Enum.map(tokens, &{:token, &1}) ++ Enum.map(cards, &{:card, &1})
      run(fn -> do_all(user, jobs) end)
      {:ok, length(jobs)}
    else
      {:error, :unavailable}
    end
  end

  defp do_all(user, jobs) do
    total = length(jobs)

    done =
      jobs
      |> Enum.with_index(1)
      |> Enum.count(fn {job, i} ->
        ok = match?({:ok, _}, upscale(job))
        broadcast(user, {:small_images, :progress, i, total})
        ok
      end)

    broadcast(user, {:small_images, :done, done})
  end

  @doc "Agrandit l'illustration d'un jeton (`{:token, t}`) ou d'une carte (`{:card, c}`)."
  def upscale({:token, %Token{} = t}) do
    replace(t.image_path, t.user_id, :tokens, fn rel, info ->
      t |> Token.changeset(%{image_path: rel, content_type: info.content_type}) |> Repo.update()
    end)
  end

  def upscale({:card, %Card{} = c}) do
    replace(c.image_path, c.user_id, :cards, fn rel, info ->
      c
      |> Card.image_changeset(%{image_path: rel, image_content_type: info.content_type})
      |> Repo.update()
    end)
  end

  defp replace(old, user_id, kind, save) do
    dest = Path.join(System.tmp_dir!(), "small-#{System.unique_integer([:positive])}.png")

    try do
      with {:ok, src} <- Storage.absolute_path(old),
           :ok <- Upscaler.upscale(src, dest),
           {:ok, rel, info} <- Storage.store_image(dest, user_id, kind),
           {:ok, record} <- save.(rel, info) do
        Storage.delete(old)
        {:ok, record}
      else
        error ->
          Logger.warning("Agrandissement impossible : #{inspect(error)}")
          {:error, error}
      end
    after
      File.rm(dest)
    end
  end

  defp broadcast(user, msg), do: Phoenix.PubSub.broadcast(AtelierMj.PubSub, topic(user.id), msg)

  defp run(fun) do
    if Application.get_env(:atelier_mj, :sync_jobs),
      do: fun.(),
      else: Task.Supervisor.start_child(AtelierMj.TaskSupervisor, fun)
  end
end
