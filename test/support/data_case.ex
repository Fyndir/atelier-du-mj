defmodule AtelierMj.DataCase do
  @moduledoc "Cas de test avec accès à la base (sandbox SQL)."
  use ExUnit.CaseTemplate

  using do
    quote do
      alias AtelierMj.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import AtelierMj.DataCase
      import AtelierMj.Fixtures
    end
  end

  setup tags do
    AtelierMj.DataCase.setup_sandbox(tags)
    :ok
  end

  def setup_sandbox(tags) do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(AtelierMj.Repo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
  end

  def errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
