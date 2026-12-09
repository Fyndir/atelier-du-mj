defmodule AtelierMjWeb.AccountLive do
  @moduledoc "Changement de son propre mot de passe."
  use AtelierMjWeb, :live_view

  alias AtelierMj.Accounts

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Mon compte", form: blank_form())}
  end

  @impl true
  def handle_event("save", %{"user" => params}, socket) do
    %{"current_password" => current} = params
    user = socket.assigns.current_user

    case Accounts.update_password(
           user,
           current,
           Map.take(params, ["password", "password_confirmation"])
         ) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> put_flash(:info, "Mot de passe modifié. Reconnectez-vous.")
         |> redirect(to: ~p"/login")}

      {:error, cs} ->
        {:noreply, assign(socket, form: to_form(cs, as: :user))}
    end
  end

  defp blank_form, do: to_form(%{}, as: :user)

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      Mon compte
      <:subtitle>{@current_user.email}{if @current_user.admin, do: " · administrateur"}</:subtitle>
    </.header>

    <div class="narrow">
      <h2>Changer de mot de passe</h2>
      <.form for={@form} id="password-form" phx-submit="save">
        <.input
          field={@form[:current_password]}
          type="password"
          label="Mot de passe actuel"
          required
          value=""
        />
        <.input
          field={@form[:password]}
          type="password"
          label="Nouveau mot de passe (10 caractères min.)"
          required
          value=""
        />
        <.input
          field={@form[:password_confirmation]}
          type="password"
          label="Confirmation"
          required
          value=""
        />
        <.button type="submit" class="btn-primary">Enregistrer</.button>
      </.form>
    </div>
    """
  end
end
