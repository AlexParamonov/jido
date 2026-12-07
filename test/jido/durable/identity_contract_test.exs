defmodule Jido.Durable.IdentityContractTest do
  use Covenant.Case, component: "jido.execution", async: false

  import Jido.Test.Case, only: [signal: 2]

  alias Jido.Durable
  alias Jido.Durable.Status
  alias Jido.Test.Conversation

  defmodule Carry do
    use Jido.Action,
      id: "jido/test/durable/identity-bound/carry",
      name: "identity_bound_carry",
      description: "Carry one conversation document onward",
      schema: Jido.Joi.map(),
      output_schema: Jido.Joi.map()

    @impl true
    def run(params, _context), do: {:ok, params}
  end

  defmodule CarryingFlow do
    use Jido.Flow,
      id: "jido/test/durable/identity-bound/carrying",
      vsn: 1,
      name: "identity_bound_carrying",
      description: "Carry a conversation across a wait",
      schema: Jido.Joi.map(),
      output_schema: Jido.Joi.map()

    flow do
      step "carry", action: Carry, params: %{document: input(:document)}
      timer "hold", after_ms: 1_000
      output %{carried: result("carry")}
    end
  end

  setup do
    instance = Module.concat(__MODULE__, Instance)
    persistence = {Jido.Persistence.ETS, table: instance}
    start_supervised!({Jido, name: instance, namespace: "jido/durable/identity-test", persistence: persistence})
    %{jido: instance}
  end

  @tag obligation: "jido.execution.I22"
  test "a direct Flow resumes its saved value after display or executable changes", c do
    module = timer_module()
    compile_timer(module, "Original", 1_000)
    flow = module.flow()

    for edited <- [%{flow | description: "New description"}, %{flow | output: %{complete: false}}] do
      input = signal("durable.request", %{request_id: "direct"})
      assert {:ok, %Status{state: :waiting, ref: ref}} = Durable.start(c.jido, flow, input, now: 100)

      assert {:error, :execution_definition_changed} =
               Durable.start(c.jido, edited, input, id: ref.id, now: 100)

      assert {:ok, %Status{state: :completed}} = Durable.resume(c.jido, ref, now: 1_100)
      assert {:ok, %{complete: true}} = Durable.result(c.jido, ref)
    end
  end

  @tag obligation: "jido.execution.I22"
  test "a module-backed Flow rejects display and executable edits before resume", c do
    for {description, delay} <- [{"New description", 1_000}, {"Original", 2_000}] do
      module = timer_module()
      compile_timer(module, "Original", 1_000)

      input = signal("durable.request", %{})
      assert {:ok, %Status{state: :waiting, ref: ref}} = Durable.start(c.jido, module, input, now: 100)

      unload(module)
      compile_timer(module, description, delay)
      assert {:error, :execution_definition_changed} = Durable.resume(c.jido, ref, now: 1_100)

      unload(module)
      compile_timer(module, "Original", 1_000)
      assert {:ok, %Status{state: :completed}} = Durable.resume(c.jido, ref, now: 1_100)
    end
  end

  @tag obligation: "jido.execution.I26"
  test "a durable execution resumes a fact whose identity is a bounded reference", c do
    # The carried conversation is larger than one identity document, so writing
    # this execution has to encode the fact that holds it. Before the bound, the
    # record failed as a canonical document over Runic's item limit, here at
    # [:value][1], the same path a resumed durable Turn reads back.
    document = Conversation.document(61, 1_100)
    input = signal("identity_bound.request", %{document: document})

    assert {:ok, %Status{state: :waiting, ref: ref}} = Durable.start(c.jido, CarryingFlow, input, now: 100)
    assert {:ok, %Status{state: :completed}} = Durable.resume(c.jido, ref, now: 1_100)
    assert {:ok, %{carried: %{document: document}}} = Durable.result(c.jido, ref)
    assert length(document["thread"]["entries"]) == 61
  end

  defp timer_module do
    module = Module.concat(__MODULE__, "Timer#{System.unique_integer([:positive])}")
    on_exit(fn -> unload(module) end)
    module
  end

  defp compile_timer(module, description, delay) do
    Code.compile_quoted(
      quote do
        defmodule unquote(module) do
          use Jido.Flow, name: "versioned_wait", description: unquote(description)

          flow do
            timer "timer", after_ms: unquote(delay)
            output %{complete: true, timer: result("timer")}
          end
        end
      end
    )
  end

  defp unload(module) do
    :code.purge(module)
    :code.delete(module)
  end
end
