defmodule Gentask.JobQueueTest do
  use ExUnit.Case, async: true

  alias Gentask.JobQueue

  test "reports queued and running jobs" do
    test_pid = self()

    task_supervisor =
      start_supervised!({Task.Supervisor, name: unique_name("status_task_supervisor")})

    queue =
      start_supervised!(
        {JobQueue, name: unique_name("status_queue"), task_supervisor: task_supervisor}
      )

    for _ <- 1..4 do
      JobQueue.enqueue(queue, fn ->
        send(test_pid, {:started, self()})

        receive do
          :release -> :ok
        end
      end)
    end

    started_pids = Enum.map(1..3, fn _ -> assert_receive {:started, pid}; pid end)

    assert %{queue_size: 1, running_jobs: 3} = JobQueue.status(queue)

    Enum.each(started_pids, &send(&1, :release))

    assert_receive {:started, next_pid}
    send(next_pid, :release)
    assert %{queue_size: 0, running_jobs: 0} = eventually(fn -> JobQueue.status(queue) end)
  end

  test "does not run more than three jobs at once" do
    test_pid = self()

    task_supervisor =
      start_supervised!({Task.Supervisor, name: unique_name("limit_task_supervisor")})

    queue =
      start_supervised!(
        {JobQueue, name: unique_name("limit_queue"), task_supervisor: task_supervisor}
      )

    for index <- 1..6 do
      JobQueue.enqueue(queue, fn ->
        send(test_pid, {:started, index, self()})

        receive do
          :release -> :ok
        end
      end)
    end

    started =
      Enum.map(1..3, fn _ ->
        assert_receive {:started, index, pid}
        {index, pid}
      end)

    refute_receive {:started, _, _}
    assert length(started) == 3

    Enum.each(started, fn {_index, pid} -> send(pid, :release) end)

    Enum.each(1..3, fn _ ->
      assert_receive {:started, _index, pid}
      send(pid, :release)
    end)

    assert %{queue_size: 0, running_jobs: 0} = eventually(fn -> JobQueue.status(queue) end)
  end

  test "keeps processing after a job crashes and retries once" do
    test_pid = self()
    agent_name = unique_name("attempt_agent")

    start_supervised!({Agent, fn -> 0 end, name: agent_name})

    task_supervisor =
      start_supervised!({Task.Supervisor, name: unique_name("fault_task_supervisor")})

    queue =
      start_supervised!(
        {JobQueue, name: unique_name("fault_queue"), task_supervisor: task_supervisor}
      )

    crashing_job = fn ->
      attempt = Agent.get_and_update(agent_name, fn value -> {value + 1, value + 1} end)

      if attempt == 1 do
        raise "boom"
      else
        send(test_pid, :retried_job_finished)
      end
    end

    JobQueue.enqueue(queue, crashing_job)

    JobQueue.enqueue(queue, fn ->
      send(test_pid, :healthy_job_finished)
    end)

    assert_receive :healthy_job_finished
    assert_receive :retried_job_finished
    assert %{queue_size: 0, running_jobs: 0} = eventually(fn -> JobQueue.status(queue) end)
  end

  defp eventually(fun, attempts \\ 50)

  defp eventually(fun, 1), do: fun.()

  defp eventually(fun, attempts) do
    result = fun.()

    if result == %{queue_size: 0, running_jobs: 0} do
      result
    else
      receive do
      after
        20 -> eventually(fun, attempts - 1)
      end
    end
  end

  defp unique_name(prefix) do
    :"#{prefix}_#{System.unique_integer([:positive])}"
  end
end
