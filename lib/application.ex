defmodule Text.Application do
  @moduledoc false

  use Application

  @impl Application
  def start(_type, _arguments) do
    children = [
      Text.Cache
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: Text.Supervisor)
  end
end
