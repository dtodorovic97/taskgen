defmodule Gentask.JobQueue do
  @moduledoc """
  In-memory background job processor with bounded concurrency.
  """

  use GenServer

  @max_running_jobs 3
  @default_task_supervisor Gentask.JobQueue.TaskSupervisor

  defmodule Job do
    @enforce_keys [:id, :fun]
    defstruct [:id, :fun, retries_left: 1]
  end

  @type status :: %{
          queue_size: non_neg_integer(),
          running_jobs: non_neg_integer()
        }

  def start_link(opts) do
    {server_opts, init_opts} = Keyword.split(opts, [:name])
    server_opts = Keyword.put_new(server_opts, :name, __MODULE__)

    GenServer.start_link(__MODULE__, init_opts, server_opts)
  end

  def enqueue(job_fun) when is_function(job_fun, 0) do
    enqueue(__MODULE__, job_fun)
  end

  def enqueue(server, job_fun) when is_function(job_fun, 0) do
    GenServer.cast(server, {:enqueue, job_fun})
  end

  def status do
    status(__MODULE__)
  end

  def status(server) do
    GenServer.call(server, :status)
  end

  @impl true
  def init(opts) do
    state = %{
      queue: :queue.new(),
      running: %{},
      next_id: 1,
      task_supervisor: Keyword.get(opts, :task_supervisor, @default_task_supervisor)
    }

    {:ok, state}
  end

  @impl true
  def handle_cast({:enqueue, job_fun}, state) do
    job = %Job{id: state.next_id, fun: job_fun}

    state =
      state
      |> enqueue_job(job)
      |> Map.update!(:next_id, &(&1 + 1))
      |> maybe_start_jobs()

    {:noreply, state}
  end

  @impl true
  def handle_call(:status, _from, state) do
    reply = %{
      queue_size: :queue.len(state.queue),
      running_jobs: map_size(state.running)
    }

    {:reply, reply, state}
  end

  @impl true
  def handle_info({ref, _result}, state) do
    case Map.pop(state.running, ref) do
      {nil, state} ->
        {:noreply, state}

      {_job, state} ->
        Process.demonitor(ref, [:flush])
        {:noreply, maybe_start_jobs(state)}
    end
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, reason}, state) do
    case Map.pop(state.running, ref) do
      {nil, state} ->
        {:noreply, state}

      {job, state} ->
        state =
          case reason do
            :normal ->
              state

            _ ->
              log_failure(job, reason)
              maybe_retry_job(state, job)
          end

        {:noreply, maybe_start_jobs(state)}
    end
  end

  defp enqueue_job(state, job) do
    Map.update!(state, :queue, &:queue.in(job, &1))
  end

  defp maybe_start_jobs(state) do
    if map_size(state.running) < @max_running_jobs and not :queue.is_empty(state.queue) do
      {{:value, job}, queue} = :queue.out(state.queue)
      task = Task.Supervisor.async_nolink(state.task_supervisor, job.fun)

      state
      |> Map.put(:queue, queue)
      |> put_in([:running, task.ref], job)
      |> maybe_start_jobs()
    else
      state
    end
  end

  defp maybe_retry_job(state, %Job{retries_left: retries_left} = job) when retries_left > 0 do
    retry_job = %{job | retries_left: retries_left - 1}
    enqueue_job(state, retry_job)
  end

  defp maybe_retry_job(state, _job), do: state

  defp log_failure(job, reason) do
    IO.puts("Job #{job.id} failed: #{Exception.format_exit(reason)}")
  end
end
