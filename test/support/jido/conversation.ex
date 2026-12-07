defmodule Jido.Test.Conversation do
  @moduledoc false

  # A conversation shaped like a ReAct turn's Session carrier: one tool-result
  # entry per round, each retaining a structured result of `lines` items. Identity
  # documents grow with the entry count, so this is the volume a long turn carries.

  alias Jido.Session

  @epoch 1_700_000_000_000

  @doc "A Session document with `entries` tool-result entries of `lines` items each."
  def document(entries, lines), do: entries |> session(lines) |> Session.encode()

  @doc "A Session with `entries` tool-result entries of `lines` items each."
  def session(entries, lines) do
    1..entries
    |> Enum.map(&entry(&1, lines))
    |> Enum.reduce(Session.new(id: "session:contract", now: @epoch), &Session.append(&2, &1))
    |> stamped(@epoch)
  end

  defp entry(index, lines) do
    content = for(line <- 1..lines, do: "path#{line}.ex")

    %{
      id: "entry-#{index}",
      kind: :tool_result,
      at: @epoch + index,
      payload: %{role: :tool, tool_call_id: "call-#{index}", name: "search_files", content: content},
      refs: %{request_id: "req-#{index}", run_id: "run-#{index}"}
    }
  end

  # Thread.append stamps the wall clock and Session.encode/1 publishes it, so a
  # recorded digest must fix both to be reproducible.
  defp stamped(session, at), do: %{session | updated_at: at, thread: %{session.thread | updated_at: at}}
end
