defmodule AtelierMj.Accounts do
  @moduledoc """
  Comptes utilisateurs. Il n'y a pas d'inscription publique : seuls les
  administrateurs créent des comptes.
  """
  import Ecto.Query
  require Logger

  alias AtelierMj.Repo
  alias AtelierMj.Accounts.User

  def get_user(id), do: Repo.get(User, id)
  def get_user!(id), do: Repo.get!(User, id)

  def list_users, do: Repo.all(from u in User, order_by: [asc: u.email])

  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    user = Repo.get_by(User, email: String.downcase(String.trim(email)))
    if User.valid_password?(user, password), do: user
  end

  def change_new_user(attrs \\ %{}), do: User.create_changeset(%User{}, attrs)

  def create_user(attrs) do
    with {:ok, user} <- %User{} |> User.create_changeset(attrs) |> Repo.insert() do
      Logger.info("Compte créé : #{user.email} (admin=#{user.admin})", event: :user_created)
      {:ok, user}
    end
  end

  def change_password(user, attrs \\ %{}), do: User.password_changeset(user, attrs)

  def update_password(%User{} = user, current_password, attrs) do
    if User.valid_password?(user, current_password) do
      with {:ok, user} <- user |> User.password_changeset(attrs) |> Repo.update() do
        Logger.info("Mot de passe modifié pour #{user.email}", event: :password_changed)
        {:ok, user}
      end
    else
      changeset =
        user
        |> User.password_changeset(attrs)
        |> Ecto.Changeset.add_error(:current_password, "incorrect")

      {:error, %{changeset | action: :update}}
    end
  end

  @doc "Réinitialisation par un administrateur (sans l'ancien mot de passe)."
  def reset_password(%User{} = user, password) do
    with {:ok, user} <-
           user
           |> User.password_changeset(%{password: password, password_confirmation: password})
           |> Repo.update() do
      Logger.info("Mot de passe réinitialisé pour #{user.email}", event: :password_reset)
      {:ok, user}
    end
  end

  def set_admin(%User{} = user, admin?) do
    if not admin? and last_admin?(user) do
      {:error, :last_admin}
    else
      user |> User.admin_changeset(%{admin: admin?}) |> Repo.update()
    end
  end

  def delete_user(%User{} = user) do
    if last_admin?(user) do
      {:error, :last_admin}
    else
      with {:ok, user} <- Repo.delete(user) do
        AtelierMj.Storage.delete_user_files(user.id)
        Logger.info("Compte supprimé : #{user.email}", event: :user_deleted)
        {:ok, user}
      end
    end
  end

  defp last_admin?(%User{admin: true}) do
    Repo.aggregate(from(u in User, where: u.admin), :count) <= 1
  end

  defp last_admin?(_), do: false

  @doc """
  Crée le premier administrateur s'il n'en existe aucun. Sans effet sinon.
  """
  def ensure_initial_admin(email, password) do
    cond do
      Repo.exists?(from u in User, where: u.admin) ->
        :exists

      is_nil(email) or is_nil(password) ->
        Logger.warning(
          "Aucun administrateur : définissez ADMIN_EMAIL et ADMIN_PASSWORD puis redémarrez.",
          event: :admin_missing
        )

        :missing_credentials

      true ->
        case create_user(%{email: email, password: password, admin: true}) do
          {:ok, user} ->
            {:created, user}

          {:error, changeset} ->
            Logger.error("Création de l'administrateur impossible : #{inspect(changeset.errors)}",
              event: :admin_error
            )

            {:error, changeset}
        end
    end
  end
end
