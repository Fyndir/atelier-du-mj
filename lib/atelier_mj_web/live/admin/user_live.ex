defmodule AtelierMjWeb.Admin.UserLive do
  @moduledoc """
  Administration des comptes. C'est le seul endroit où l'on peut créer un
  utilisateur : il n'existe pas d'inscription publique.
  """
  use AtelierMjWeb, :live_view

  alias AtelierMj.Accounts
  alias AtelierMjWeb.UserAuth

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Utilisateurs", reset_for: nil)
     |> assign(form: to_form(Accounts.change_new_user()))
     |> load_users()}
  end

  @impl true
  def handle_event("validate", %{"user" => attrs}, socket) do
    cs = Accounts.change_new_user(attrs) |> Map.put(:action, :validate)
    {:noreply, assign(socket, form: to_form(cs))}
  end

  def handle_event("create", %{"user" => attrs}, socket) do
    case Accounts.create_user(attrs) do
      {:ok, user} ->
        {:noreply,
         socket
         |> put_flash(:info, "Compte créé pour #{user.email}.")
         |> assign(form: to_form(Accounts.change_new_user()))
         |> load_users()}

      {:error, cs} ->
        {:noreply, assign(socket, form: to_form(cs))}
    end
  end

  def handle_event("toggle_admin", %{"id" => id}, socket) do
    user = Accounts.get_user!(id)

    case Accounts.set_admin(user, !user.admin) do
      {:ok, _} ->
        {:noreply, load_users(socket)}

      {:error, :last_admin} ->
        {:noreply, put_flash(socket, :error, "Il doit rester au moins un administrateur.")}
    end
  end

  def handle_event("show_reset", %{"id" => id}, socket) do
    {:noreply, assign(socket, reset_for: String.to_integer(id))}
  end

  def handle_event("reset", %{"user_id" => id, "password" => password}, socket) do
    user = Accounts.get_user!(id)

    case Accounts.reset_password(user, password) do
      {:ok, user} ->
        UserAuth.disconnect_user(user)

        {:noreply,
         socket
         |> assign(reset_for: nil)
         |> put_flash(:info, "Mot de passe de #{user.email} réinitialisé.")}

      {:error, cs} ->
        msg = Enum.map_join(cs.errors, ", ", fn {_f, e} -> translate_error(e) end)
        {:noreply, put_flash(socket, :error, "Mot de passe refusé : #{msg}")}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    user = Accounts.get_user!(id)

    cond do
      user.id == socket.assigns.current_user.id ->
        {:noreply, put_flash(socket, :error, "Vous ne pouvez pas supprimer votre propre compte.")}

      true ->
        case Accounts.delete_user(user) do
          {:ok, user} ->
            UserAuth.disconnect_user(user)

            {:noreply,
             socket |> put_flash(:info, "Compte #{user.email} supprimé.") |> load_users()}

          {:error, :last_admin} ->
            {:noreply, put_flash(socket, :error, "Il doit rester au moins un administrateur.")}
        end
    end
  end

  defp load_users(socket), do: assign(socket, users: Accounts.list_users())

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      Utilisateurs
      <:subtitle>Création et gestion des comptes (réservé aux administrateurs).</:subtitle>
    </.header>

    <section class="panel-block">
      <h2>Nouveau compte</h2>
      <.form
        for={@form}
        id="new-user-form"
        phx-change="validate"
        phx-submit="create"
        class="inline-create"
      >
        <.input field={@form[:email]} type="email" label="Adresse e-mail" required />
        <.input
          field={@form[:password]}
          type="password"
          label="Mot de passe (10 caractères min.)"
          required
        />
        <.input field={@form[:admin]} type="checkbox" label="Administrateur" />
        <.button type="submit" class="btn-primary">Créer le compte</.button>
      </.form>
    </section>

    <table class="table" id="users">
      <thead>
        <tr>
          <th>E-mail</th>
          <th>Rôle</th>
          <th>Créé le</th>
          <th></th>
        </tr>
      </thead>
      <tbody>
        <tr :for={u <- @users} id={"user-#{u.id}"}>
          <td>{u.email}</td>
          <td>{if u.admin, do: "Administrateur", else: "Utilisateur"}</td>
          <td>{Calendar.strftime(u.inserted_at, "%d/%m/%Y")}</td>
          <td class="actions">
            <button type="button" class="btn btn-small" phx-click="toggle_admin" phx-value-id={u.id}>
              {if u.admin, do: "Retirer admin", else: "Rendre admin"}
            </button>
            <button
              :if={@reset_for != u.id}
              type="button"
              class="btn btn-small"
              phx-click="show_reset"
              phx-value-id={u.id}
            >
              Réinitialiser le mot de passe
            </button>
            <form :if={@reset_for == u.id} phx-submit="reset" class="inline-form">
              <input type="hidden" name="user_id" value={u.id} />
              <input
                type="password"
                name="password"
                placeholder="Nouveau mot de passe"
                minlength="10"
                required
              />
              <button type="submit" class="btn btn-small btn-primary">OK</button>
            </form>
            <button
              :if={u.id != @current_user.id}
              type="button"
              class="btn btn-small btn-danger"
              phx-click="delete"
              phx-value-id={u.id}
              data-confirm={"Supprimer #{u.email} et toutes ses cartes et jetons ?"}
            >
              Supprimer
            </button>
          </td>
        </tr>
      </tbody>
    </table>
    """
  end
end
