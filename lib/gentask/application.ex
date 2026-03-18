defmodule Gentask.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      GentaskWeb.Telemetry,
      Gentask.Repo,
      {DNSCluster, query: Application.get_env(:gentask, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Gentask.PubSub},
      {Task.Supervisor, name: Gentask.JobQueue.TaskSupervisor},
      Gentask.JobQueue,
      # Start a worker by calling: Gentask.Worker.start_link(arg)
      # {Gentask.Worker, arg},
      # Start to serve requests, typically the last entry
      GentaskWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Gentask.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    GentaskWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
