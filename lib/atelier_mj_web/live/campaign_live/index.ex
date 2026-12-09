defmodule AtelierMjWeb.CampaignLive.Index do
  @moduledoc "Campagnes et import de livres PDF."
  use AtelierMjWeb, :live_view

  alias AtelierMj.Campaigns

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Campagnes", form: to_form(%{"name" => ""}, as: :campaign))
     |> allow_upload(:pdf,
       accept: ~w(.pdf),
       max_entries: 1,
       max_file_size: Application.fetch_env!(:atelier_mj, :max_pdf_bytes)
     )
     |> load()}
  end

  @impl true
  def handle_event("validate", _params, socket), do: {:noreply, socket}

  def handle_event("import", _params, socket) do
    user = socket.assigns.current_user

    results =
      consume_uploaded_entries(socket, :pdf, fn %{path: path}, entry ->
        {:ok, Campaigns.create_import(user, path, entry.client_name)}
      end)

    case results do
      [{:ok, import}] ->
        {:noreply, push_navigate(socket, to: ~p"/imports/#{import.id}")}

      [{:error, :not_a_pdf}] ->
        {:noreply, put_flash(socket, :error, "Ce fichier n'est pas un PDF.")}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("create", %{"campaign" => attrs}, socket) do
    case Campaigns.create_campaign(socket.assigns.current_user, attrs) do
      {:ok, c} -> {:noreply, push_navigate(socket, to: ~p"/campaigns/#{c.id}")}
      {:error, cs} -> {:noreply, assign(socket, form: to_form(cs, as: :campaign))}
    end
  end

  def handle_event("delete_import", %{"id" => id}, socket) do
    if i = Campaigns.get_import(socket.assigns.current_user, id), do: Campaigns.delete_import(i)
    {:noreply, load(socket)}
  end

  defp load(socket) do
    user = socket.assigns.current_user

    assign(socket,
      campaigns: Campaigns.list_campaigns(user),
      imports: Campaigns.list_imports(user)
    )
  end

  defp status_label("pending"), do: "En attente"
  defp status_label("analyzing"), do: "Analyse…"
  defp status_label("ready"), do: "Prêt : choisissez les donjons"
  defp status_label("generating"), do: "Génération…"
  defp status_label("generated"), do: "Campagne créée"
  defp status_label("failed"), do: "Échec"
  defp status_label(s), do: s

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      Campagnes
      <:subtitle>
        Une campagne regroupe plusieurs donjons. Importez un livre PDF pour la créer automatiquement.
      </:subtitle>
    </.header>

    <div class="import-grid">
      <section class="panel-block">
        <h2>Importer un livre (PDF)</h2>
        <p class="hint">
          PDF numérique de votre livre. L'outil repère les donjons, les monstres, les PNJ, les objets
          magiques et leurs illustrations ; vous choisissez ensuite les donjons à générer.
          Le fichier reste sur votre serveur.
        </p>
        <form id="pdf-form" phx-change="validate" phx-submit="import">
          <label class="dropzone dropzone-small" phx-drop-target={@uploads.pdf.ref}>
            <.live_file_input upload={@uploads.pdf} />
            <span>Choisir le PDF</span>
          </label>
          <div :for={entry <- @uploads.pdf.entries} class="upload-entry">
            <span>{entry.client_name}</span>
            <progress value={entry.progress} max="100">{entry.progress}%</progress>
          </div>
          <p :for={err <- upload_errors(@uploads.pdf)} class="field-error">
            {AtelierMjWeb.MapLive.Index.upload_error(err)}
          </p>
          <.button type="submit" class="btn-primary" disabled={@uploads.pdf.entries == []}>
            Analyser le PDF
          </.button>
        </form>
      </section>

      <section class="panel-block">
        <h2>Campagne vide</h2>
        <.form for={@form} id="new-campaign-form" phx-submit="create" class="inline-create">
          <.input field={@form[:name]} label="Nom" required />
          <.button type="submit">Créer</.button>
        </.form>
      </section>
    </div>

    <h2 :if={@imports != []}>Imports</h2>
    <table :if={@imports != []} class="table" id="imports">
      <tbody>
        <tr :for={i <- @imports} id={"import-#{i.id}"}>
          <td><.link navigate={~p"/imports/#{i.id}"}>{i.filename}</.link></td>
          <td>{status_label(i.status)}</td>
          <td class="actions">
            <.link
              :if={i.campaign_id}
              navigate={~p"/campaigns/#{i.campaign_id}"}
              class="btn btn-small"
            >
              Voir la campagne
            </.link>
            <button
              type="button"
              class="btn btn-small btn-danger"
              phx-click="delete_import"
              phx-value-id={i.id}
              data-confirm="Supprimer cet import (le PDF et les images extraites) ? Les campagnes déjà créées restent."
            >
              Supprimer
            </button>
          </td>
        </tr>
      </tbody>
    </table>

    <h2>Mes campagnes</h2>
    <p :if={@campaigns == []} class="empty">Aucune campagne pour l'instant.</p>
    <table :if={@campaigns != []} class="table" id="campaigns">
      <tbody>
        <tr :for={c <- @campaigns} id={"campaign-#{c.id}"}>
          <td><.link navigate={~p"/campaigns/#{c.id}"}>{c.name}</.link></td>
          <td>{length(c.dungeons)} donjon(s)</td>
        </tr>
      </tbody>
    </table>
    """
  end
end
