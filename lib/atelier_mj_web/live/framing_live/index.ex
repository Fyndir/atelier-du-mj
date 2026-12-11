defmodule AtelierMjWeb.FramingLive.Index do
  @moduledoc """
  Vérification des cadrages : tous les jetons et dos de cartes illustrés, tels
  qu'imprimés, pour repérer d'un coup d'œil une tête coupée et la corriger.
  """
  use AtelierMjWeb, :live_view

  alias AtelierMj.{Cards, Tokens}
  alias AtelierMjWeb.ImageURL

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket |> assign(page_title: "Cadrages") |> load()}
  end

  defp load(socket) do
    user = socket.assigns.current_user

    tokens =
      user |> Tokens.list_tokens() |> Enum.filter(&(&1.content_type != "image/svg+xml"))

    cards = user |> Cards.list_cards() |> Enum.filter(& &1.image_path)
    assign(socket, tokens: tokens, cards: cards)
  end

  @impl true
  def handle_event("auto_token", %{"id" => id}, socket) do
    with %{} = token <- Tokens.get_token(socket.assigns.current_user, id),
         do: Tokens.auto_crop(token)

    {:noreply, load(socket)}
  end

  def handle_event("auto_card", %{"id" => id}, socket) do
    with %{} = card <- Cards.get_card(socket.assigns.current_user, id),
         do: Cards.auto_focus(card)

    {:noreply, load(socket)}
  end

  def handle_event("auto_all", _params, socket) do
    Enum.each(socket.assigns.tokens, &Tokens.auto_crop/1)
    Enum.each(socket.assigns.cards, &Cards.auto_focus/1)

    {:noreply,
     socket
     |> load()
     |> put_flash(:info, "Cadrage automatique refait pour tous les jetons et dos de cartes.")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <header class="page-header">
      <h1>Cadrages</h1>
      <p class="muted">
        Jetons et dos de cartes tels qu'imprimés. Corrigez ceux dont le sujet est coupé.
      </p>
      <.button
        phx-click="auto_all"
        id="auto-all"
        data-confirm="Refaire le cadrage automatique de tout ? Les réglages à la main seront remplacés."
      >
        Cadrage automatique pour tout
      </.button>
    </header>

    <section class="framing-section" id="framing-tokens">
      <h2>Jetons ({length(@tokens)})</h2>
      <p :if={@tokens == []} class="muted">Aucun jeton illustré.</p>
      <div class="framing-grid">
        <figure :for={t <- @tokens} class="framing-item" id={"framing-token-#{t.id}"}>
          <div class={["framing-token", t.shape == "circle" && "framing-round"]}>
            <img src={ImageURL.token_src(t)} alt={t.name} style={ImageURL.token_style(t)} />
          </div>
          <figcaption>
            <span class="framing-name">{t.name}</span>
            <span class="framing-actions">
              <button type="button" class="btn btn-small" phx-click="auto_token" phx-value-id={t.id}>
                Auto
              </button>
              <.link navigate={~p"/tokens?framing=#{t.id}"} class="btn btn-small">Régler</.link>
            </span>
          </figcaption>
        </figure>
      </div>
    </section>

    <section class="framing-section" id="framing-cards">
      <h2>Dos de cartes ({length(@cards)})</h2>
      <p :if={@cards == []} class="muted">Aucune carte illustrée.</p>
      <div class="framing-grid">
        <figure :for={c <- @cards} class="framing-item" id={"framing-card-#{c.id}"}>
          <div class="framing-card">
            <img
              src={ImageURL.card_image_src(c)}
              alt={c.name}
              class={"fit-#{c.image_fit || "cover"}"}
              style={ImageURL.focus_style(c)}
            />
          </div>
          <figcaption>
            <span class="framing-name">{c.name}</span>
            <span class="framing-actions">
              <button type="button" class="btn btn-small" phx-click="auto_card" phx-value-id={c.id}>
                Auto
              </button>
              <.link navigate={~p"/cards/#{c.id}?framing=1"} class="btn btn-small">Régler</.link>
            </span>
          </figcaption>
        </figure>
      </div>
    </section>
    """
  end
end
