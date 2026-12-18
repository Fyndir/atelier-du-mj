defmodule AtelierMj.FakePrinter do
  @moduledoc """
  Imprimeur simulé : enregistre chaque appel dans un Agent (consultable par
  `calls/0`) et répond comme The Game Crafter.
  """
  @behaviour AtelierMj.Orders.Printer

  def start, do: Agent.start(fn -> [] end, name: __MODULE__)

  def calls do
    case Process.whereis(__MODULE__) do
      nil -> []
      _ -> __MODULE__ |> Agent.get(& &1) |> Enum.reverse()
    end
  end

  def reset do
    if Process.whereis(__MODULE__), do: Agent.update(__MODULE__, fn _ -> [] end), else: start()
  end

  defp record(call) do
    if Process.whereis(__MODULE__), do: Agent.update(__MODULE__, &[call | &1])
  end

  @products [
    %{
      "identity" => "LargeStoutBoxTop",
      "create_api" => "/api/boxtop",
      "size" => %{"pixels" => [3450, 3450]}
    },
    %{
      "identity" => "BiFoldMat",
      "create_api" => "/api/twosidedset",
      "size" => %{"pixels" => [2475, 2475]},
      "finished_inches" => ["8", "8", "0.013"],
      "child" => %{"create_api" => "/api/twosided", "parent_id" => "set_id"}
    },
    %{
      "identity" => "LargeSquareBoard",
      "create_api" => "/api/twosidedset",
      "size" => %{"pixels" => [3075, 3075]},
      "finished_inches" => ["10", "10", "0.067"],
      "child" => %{"create_api" => "/api/twosided", "parent_id" => "set_id"}
    },
    %{
      "identity" => "BiFoldBoard",
      "create_api" => "/api/onesidedgloss",
      "size" => %{"pixels" => [2775, 5475]},
      "finished_inches" => ["9", "18", "0.065"]
    },
    %{
      "identity" => "LargeQuadFoldBoard",
      "create_api" => "/api/onesidedgloss",
      "size" => %{"pixels" => [6075, 6075]},
      "finished_inches" => ["20", "20", "0.065"]
    },
    %{
      "identity" => "HexMat",
      "create_api" => "/api/twosidedset",
      "size" => %{"pixels" => [1650, 1425]},
      "finished_inches" => ["5.25", "4.5", "0.013"]
    },
    %{
      "identity" => "PokerDeck",
      "create_api" => "/api/deck",
      "size" => %{"pixels" => [825, 1125]},
      "child" => %{"create_api" => "/api/card", "parent_id" => "deck_id"}
    },
    %{
      "identity" => "MiniDeck",
      "create_api" => "/api/deck",
      "size" => %{"pixels" => [600, 825]},
      "child" => %{"create_api" => "/api/card", "parent_id" => "deck_id"}
    },
    %{
      "identity" => "LargeSquareChit",
      "create_api" => "/api/twosidedsluggedset",
      "size" => %{"pixels" => [375, 375]},
      "child" => %{"create_api" => "/api/twosidedslugged", "parent_id" => "set_id"}
    },
    %{
      "identity" => "SmallCircleChit",
      "create_api" => "/api/twosidedsluggedset",
      "size" => %{"pixels" => [225, 225]},
      "child" => %{"create_api" => "/api/twosidedslugged", "parent_id" => "set_id"}
    },
    %{
      "identity" => "CustomLargePunchout",
      "create_api" => "/api/customcuttwosidedslugged",
      "size" => %{"pixels" => [2475, 3150]}
    }
  ]

  @impl true
  def login("refus", _password, _key), do: {:error, {:tgc, "bad password"}}

  def login(username, _password, key) do
    record({:login, username, key})
    {:ok, %{session_id: "S1", user_id: "U1", api_key_id: key}}
  end

  @impl true
  def account(_s), do: {:ok, %{root_folder_id: "F1", designer_ids: ["D1"]}}

  @impl true
  def products, do: {:ok, @products}

  @impl true
  def create(_s, path, params) do
    record({:create, path, Map.new(params)})
    {:ok, %{"id" => "#{Path.basename(path)}-#{System.unique_integer([:positive])}"}}
  end

  @impl true
  def update(_s, path, params) do
    record({:update, path, Map.new(params)})
    {:ok, %{}}
  end

  @impl true
  def upload(_s, folder, path, name, fields \\ []) do
    record({:upload, folder, Path.basename(path), name})
    if fields != [], do: record({:upload_fields, Path.basename(path), Map.new(fields)})
    {:ok, %{"id" => "file-#{System.unique_integer([:positive])}"}}
  end

  @impl true
  def find_part(_s, _search), do: {:ok, %{"id" => "PART-MARKER"}}

  @impl true
  def delete_game(_s, id),
    do:
      (
        record({:delete_game, id})
        :ok
      )
end
