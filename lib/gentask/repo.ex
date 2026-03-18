defmodule Gentask.Repo do
  use Ecto.Repo,
    otp_app: :gentask,
    adapter: Ecto.Adapters.Postgres
end
