defmodule AtelierMj.Orders.Printer do
  @moduledoc "Imprimeur à la demande (The Game Crafter ; remplacé par un double dans les tests)."

  @type session :: %{session_id: String.t(), user_id: String.t(), api_key_id: String.t()}

  @callback login(String.t(), String.t(), String.t()) :: {:ok, session} | {:error, term}
  @callback account(session) ::
              {:ok, %{root_folder_id: String.t(), designer_ids: [String.t()]}} | {:error, term}
  @callback products() :: {:ok, [map]} | {:error, term}
  @callback create(session, String.t(), keyword) :: {:ok, map} | {:error, term}
  @callback upload(session, String.t(), Path.t(), String.t()) :: {:ok, map} | {:error, term}
  @callback find_part(session, String.t()) :: {:ok, map | nil} | {:error, term}
  @callback game(session, String.t()) :: {:ok, map} | {:error, term}
  @callback cart_with(session, String.t()) :: {:ok, String.t()} | {:error, term}
  @callback delete_game(session, String.t()) :: :ok | {:error, term}
end
