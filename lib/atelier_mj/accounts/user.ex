defmodule AtelierMj.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  @min_password 10

  schema "users" do
    field :email, :string
    field :password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :admin, :boolean, default: false

    timestamps(type: :utc_datetime)
  end

  @doc "Création d'un compte (réservée aux administrateurs)."
  def create_changeset(user, attrs) do
    user
    |> cast(attrs, [:email, :password, :admin])
    |> validate_email()
    |> validate_password()
  end

  @doc "Changement de mot de passe."
  def password_changeset(user, attrs) do
    user
    |> cast(attrs, [:password])
    |> validate_confirmation(:password, message: "ne correspond pas")
    |> validate_password()
  end

  def admin_changeset(user, attrs), do: cast(user, attrs, [:admin])

  defp validate_email(changeset) do
    changeset
    |> validate_required([:email], message: "obligatoire")
    |> update_change(:email, &String.downcase(String.trim(&1)))
    |> validate_format(:email, ~r/^[^\s@]+@[^\s@]+$/, message: "adresse invalide")
    |> validate_length(:email, max: 160)
    |> unsafe_validate_unique(:email, AtelierMj.Repo, message: "déjà utilisé")
    |> unique_constraint(:email, message: "déjà utilisé")
  end

  defp validate_password(changeset) do
    changeset
    |> validate_required([:password], message: "obligatoire")
    |> validate_length(:password,
      min: @min_password,
      max: 72,
      message: "doit contenir entre #{@min_password} et 72 caractères"
    )
    |> hash_password()
  end

  defp hash_password(changeset) do
    password = get_change(changeset, :password)

    if changeset.valid? and is_binary(password) do
      changeset
      |> put_change(:hashed_password, Pbkdf2.hash_pwd_salt(password))
      |> delete_change(:password)
    else
      changeset
    end
  end

  @doc "Vérifie un mot de passe en temps constant."
  def valid_password?(%__MODULE__{hashed_password: hashed}, password)
      when is_binary(hashed) and byte_size(password) > 0 do
    Pbkdf2.verify_pass(password, hashed)
  end

  def valid_password?(_, _) do
    Pbkdf2.no_user_verify()
    false
  end
end
