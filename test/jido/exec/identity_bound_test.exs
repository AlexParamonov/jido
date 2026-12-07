defmodule Jido.Exec.IdentityBoundTest do
  @moduledoc """
  A fact's identity document is the fact value itself while that whole document fits
  Jido's identity bound. A larger value is referenced field by field, and every field is
  referenced when those references do not fit together, so every Jido fact payload digest,
  and the Runic Join of up to 12 of them, always encodes for a fact value map of at most
  1_023 keys. See obligation `jido.execution.I26`.
  """

  use Covenant.Case, component: "jido.execution", async: true

  alias Jido.Exec
  alias Jido.Exec.Fact
  alias Jido.Exec.Fact.LocalValue
  alias Jido.Flow
  alias Jido.Flow.Ref
  alias Jido.Session
  alias Jido.Test.Conversation
  alias Runic.Identity.Canonical
  alias Runic.Workflow.Fact, as: RunicFact

  # Jido's per-fact identity bound in canonical items, well under Runic's
  # 100_000-item document limit.
  @identity_bound 8_192
  @canonical_limit 100_000
  @epoch 1_700_000_000_000
  # A field that fits the bound on its own; two of them do not.
  @field_items 6_000

  defmodule Carry do
    use Jido.Action,
      id: "jido/test/exec/identity-bound/carry",
      name: "identity_bound_carry",
      description: "Carry one conversation document onward",
      schema: Jido.Joi.map(),
      output_schema: Jido.Joi.map()

    @impl true
    def run(params, _context), do: {:ok, params}
  end

  defmodule Merge do
    use Jido.Action,
      id: "jido/test/exec/identity-bound/merge",
      name: "identity_bound_merge",
      description: "Read both carried conversations",
      schema: Jido.Joi.map(),
      output_schema: Jido.Joi.map()

    @impl true
    def run(%{left: %{document: left}, right: %{document: right}}, _context) do
      {:ok, %{left_entries: length(left["thread"]["entries"]), right_entries: length(right["thread"]["entries"])}}
    end
  end

  defmodule WideBranch do
    use Jido.Action,
      id: "jido/test/exec/identity-bound/wide-branch",
      name: "identity_bound_wide_branch",
      description: "Carry one document onward and defer one oversized effect",
      schema: Jido.Joi.map(),
      output_schema: Jido.Joi.map()

    @impl true
    def run(%{index: index, document: document, payload: payload}, _context) do
      {:ok, %{index: index, document: document}, [%{index: index, payload: payload}]}
    end
  end

  defmodule DayIndex do
    use Jido.Action,
      id: "jido/test/exec/identity-bound/day-index",
      name: "identity_bound_day_index",
      description: "Return one day-keyed index as its own output map",
      schema: Jido.Joi.map(),
      output_schema: Jido.Joi.map()

    @impl true
    def run(%{index: index}, _context), do: {:ok, index}
  end

  defmodule DayIndexFlow do
    @moduledoc """
    `output result("index")` returns the Action's own map, so its keys become the
    fact value's own keys: where an over-bound fact meets a key Runic cannot encode.
    """

    use Jido.Flow,
      id: "jido/test/exec/identity-bound/day-index",
      vsn: 1,
      name: "identity_bound_day_index_flow",
      description: "Carry one day-keyed index to the Flow output",
      schema: Jido.Joi.map(),
      output_schema: Jido.Joi.map()

    flow do
      step "index", action: DayIndex, params: %{index: input(:index)}
      output result("index")
    end
  end

  defmodule ConversationFlow do
    @moduledoc """
    Two branches each carry one encoded Session; `merge` needs both, so Runic joins
    them and hashes both documents into one fact payload.
    """

    use Jido.Flow,
      id: "jido/test/exec/identity-bound/conversation",
      vsn: 1,
      name: "identity_bound_conversation",
      description: "Two conversation carriers joined by one consumer",
      schema: Jido.Joi.map(),
      output_schema: Jido.Joi.map()

    flow do
      step "left", action: Carry, params: %{document: input(:left_document)}
      step "right", action: Carry, params: %{document: input(:right_document)}
      step "merge", action: Merge, params: %{left: result("left"), right: result("right")}
      output result("merge")
    end
  end

  @tag obligation: "jido.execution.I26"
  test "a Join of long conversation documents settles and keeps both histories" do
    left = Conversation.document(61, 1_100)
    right = Conversation.document(55, 1_100)

    # Each contribution encodes on its own; only the Join document is over the limit.
    for document <- [left, right] do
      assert encodes?(document, @canonical_limit)
      refute encodes?(document, @identity_bound)
    end

    assert {:ok, %{left_entries: 61, right_entries: 55}} =
             Exec.run(ConversationFlow, %{left_document: left, right_document: right})
  end

  @tag obligation: "jido.execution.I26"
  test "an oversized fact becomes one bounded reference and keeps its full value" do
    value = turn_fact(20, 1_000)
    localized = Fact.localize(value)

    # The result envelope keeps its keys, so Runic still projects its ports from
    # it, and the turn inside becomes one bounded reference.
    assert %{value: %LocalValue{value: carried}, effects: [], control: :none} = localized
    assert carried === value.value

    fact = RunicFact.new(value: localized, ancestry: {:node, "parent"})
    assert Fact.value(fact) === value
    assert fact.payload_digest.domain == :payload
    assert encodes?(payload_document(localized), @identity_bound)

    assert fact.payload_digest ==
             RunicFact.new(value: Fact.localize(value), ancestry: {:node, "parent"}).payload_digest

    refute fact.payload_digest ==
             RunicFact.new(value: Fact.localize(turn_fact(20, 1_001)), ancestry: {:node, "parent"}).payload_digest
  end

  @tag obligation: "jido.execution.I26"
  test "a fact whose fields each fit the bound is bounded as a whole too" do
    # Bounding each field changes nothing here: every field fits on its own and only
    # the fact as a whole is over the bound, which is the shape a wide Join multiplies.
    value = %{
      value: %{document: list_with_items(@field_items)},
      effects: [%{payload: list_with_items(@field_items)}],
      control: :none
    }

    assert encodes?(value.value, @identity_bound)
    assert encodes?(value.effects, @identity_bound)
    refute encodes?(value, @identity_bound)

    localized = Fact.localize(value)

    # The envelope keeps its keys, so Runic still projects the component ports, and the
    # fact document stays inside the bound one fact contributes to a Join.
    assert Enum.sort(Map.keys(localized)) == [:control, :effects, :value]
    assert encodes?(payload_document(localized), @identity_bound)
    assert Fact.value(RunicFact.new(value: localized, ancestry: {:node, "parent"})) === value
  end

  @tag obligation: "jido.execution.I26"
  test "a wide Join of facts that are over the bound together settles with every branch" do
    document = Conversation.document(14, 400)
    payload = list_with_items(@field_items)
    width = 10
    names = for(index <- 1..width, do: branch_name(index, width))
    branch_fact = %{value: %{index: 1, document: document}, effects: [%{index: 1, payload: payload}], control: :none}

    # Each branch's fact is over the fact bound while each field of it is inside, and the
    # ten of them together are over Runic's document limit.
    assert encodes?(%{index: 1, document: document}, @identity_bound)
    assert encodes?([%{index: 1, payload: payload}], @identity_bound)
    refute encodes?(branch_fact, @identity_bound)
    refute encodes?(List.duplicate(branch_fact, width), @canonical_limit)

    assert {:ok, %{carried: carried}, effects} =
             Exec.run(wide_branch_flow(width), %{document: document, payload: payload})

    # Every branch's value, deferred effect and control port reached the Flow output.
    assert carried == Map.new(Enum.zip(names, 1..width))
    assert Enum.map(effects, & &1.index) == Enum.to_list(1..width)
    assert Enum.all?(effects, &(&1.payload === payload))
  end

  @tag obligation: "jido.execution.I26"
  test "an over-bound fact bounds a key Runic cannot encode the way an in-bound fact does" do
    # A key with no portable Runic identity is a reference in a rewritten fact value, and
    # the over-bound path rewrites keys too, so it stays a reference rather than raising.
    value = day_index(@field_items)

    for {_key, field} <- value, do: assert(encodes?(field, @identity_bound))
    refute encodes?(value, @identity_bound)

    localized = Fact.localize(value)
    fact = RunicFact.new(value: localized, ancestry: {:node, "parent"})

    assert encodes?(payload_document(localized), @identity_bound)
    assert Fact.value(fact) === value
  end

  @tag obligation: "jido.execution.I26"
  test "a Flow whose output map is keyed by data Runic cannot encode still runs" do
    index = day_index(@field_items)
    assert {:ok, ^index} = Exec.run(DayIndexFlow, %{index: index})
  end

  @tag obligation: "jido.execution.I26"
  test "the bound leaves room for 12 maximum-size facts in one Join document" do
    # A Join's value is the list of its contributions' values, so the bound decides the
    # widest Join of maximum-size facts that still encodes inside Runic's document limit.
    at_bound = Fact.localize(list_with_items(@identity_bound))
    assert at_bound === list_with_items(@identity_bound)

    assert encodes?(List.duplicate(at_bound, 12), @canonical_limit)
    refute encodes?(List.duplicate(at_bound, 13), @canonical_limit)
  end

  @tag obligation: "jido.execution.I26"
  test "a fact value map of about 1_000 keys keeps its data outside the bound" do
    # Referencing every field costs 8 items per key, so past about 1,000 keys the fact
    # document is over the bound even fully referenced: 1_000 keys stay inside, 1_100 do
    # not. Either way the fact keeps its data and encodes for Runic on its own.
    assert fact_bounded_at_keys(1_000)
    refute fact_bounded_at_keys(1_100)
  end

  @tag obligation: "jido.execution.I26"
  test "a fact at the bound keeps its structural identity and one over does not" do
    at_bound = list_with_items(@identity_bound)
    over_bound = list_with_items(@identity_bound + 1)

    assert Fact.localize(at_bound) === at_bound
    assert %LocalValue{value: ^over_bound} = Fact.localize(over_bound)
  end

  @tag obligation: "jido.execution.I26"
  test "a portable Session struct carrier stays inside the identity bound" do
    # A caller-owned Session struct can ride in Agent state, and its identity
    # document is its whole encoded Thread.
    value = %{agent_state: %{session: Conversation.session(20, 1_000)}, note: "turn"}
    localized = Fact.localize(value)

    assert %{note: "turn", agent_state: %LocalValue{value: carried}} = localized
    assert carried === value.agent_state

    fact = RunicFact.new(value: localized, ancestry: {:node, "parent"})
    assert Fact.value(fact) === value
    assert fact.payload_digest.domain == :payload
  end

  @tag obligation: "jido.execution.I26"
  test "the bound does not hide a document Runic cannot represent" do
    dated = Session.put_metadata(Session.new(id: "dated", now: @epoch), %{day: ~D[2026-11-19]})

    assert_raise Runic.Identity.CanonicalError, fn ->
      RunicFact.new(value: Fact.localize(%{session: dated}), ancestry: {:node, "parent"})
    end
  end

  @tag obligation: "jido.execution.I26"
  test "one value gets one identity however its fields were built" do
    document = Conversation.document(20, 1_000)
    reordered = rebuilt_in_other_order(document)

    assert reordered == document
    assert Fact.localize(reordered) === Fact.localize(document)
    assert digest_hex(Fact.localize(reordered)) == digest_hex(Fact.localize(document))
  end

  @tag obligation: "jido.execution.I26"
  test "a fact inside the bound keeps the identity digest recorded before the bound" do
    # Payload digests recorded at the pinned upstream commit, for one fact and for
    # a two-way Join of it. They must not change, or a retained continuation fails
    # rehydration verification against its stored digests.
    pins = [
      {0, "1cf26812a7439662c8a5c585ea27d0aed308e64f321c9e9d792e885ddf757d5b",
       "a2ec487ec2d68833c4aeaf677031473557519276b68fd6277122bc2348ac617e"},
      {21, "e82f46c62bcc4ffcabcd155fbb9c578aff6f737ad37e0a4043019a0bfc346e6d",
       "e8c7b7d5d30ac55d6d45467f57cee728e7fbf291fa93c4418cedbac55a6aceae"},
      {100, "b6abb6a2306779acf7dc6dbd7fbf621a186fe42b6326e286e83c2b15a8e7f803",
       "8cb2efbe04715e319a04766327f62a9b5477ed207f94efd85b1cb2957c0cc89c"}
    ]

    for {rounds, fact_digest, join_digest} <- pins do
      localized = Fact.localize(turn_fact(rounds))
      assert digest_hex(localized) == fact_digest, "#{rounds}-round fact identity changed"
      assert digest_hex([localized, localized]) == join_digest, "#{rounds}-round Join identity changed"
    end
  end

  defp turn_fact(0), do: %{value: %{answer: 42, notes: ["a", "b"]}, effects: [], control: :none}

  defp turn_fact(entries), do: turn_fact(entries, 20)

  defp turn_fact(entries, lines) do
    %{
      value: %{turn: %{session: Conversation.document(entries, lines), session_owner: :agent, tool_attempts: []}},
      effects: [],
      control: :none
    }
  end

  # `width` independent branches whose facts the Flow `output` node joins, named so that
  # canonical component order is branch order.
  defp wide_branch_flow(width) do
    Flow.new!(%{
      name: "identity_bound_wide_branch",
      components:
        for index <- 1..width do
          %{
            kind: :step,
            name: branch_name(index, width),
            action: WideBranch,
            params: %{index: index, document: Ref.input(:document), payload: Ref.input(:payload)}
          }
        end,
      output: %{carried: Map.new(1..width, &{branch_name(&1, width), Ref.result(branch_name(&1, width), :index)})}
    })
  end

  defp branch_name(index, width), do: "carry" <> String.pad_leading("#{index}", String.length("#{width}"), "0")

  # Same content, every map rebuilt from its pairs in the opposite order.
  defp rebuilt_in_other_order(value) when is_map(value) and not is_struct(value) do
    value
    |> Enum.reverse()
    |> Map.new(fn {key, item} -> {key, rebuilt_in_other_order(item)} end)
  end

  defp rebuilt_in_other_order(value) when is_list(value), do: Enum.map(value, &rebuilt_in_other_order/1)

  defp rebuilt_in_other_order(value), do: value

  # Exactly `items` canonical items: one list node plus one item per element.
  defp list_with_items(items), do: List.duplicate([], items - 1)

  # A day-keyed index over the fact bound, keyed by a value Runic cannot encode.
  defp day_index(items), do: %{~D[2026-11-19] => list_with_items(items), :reserve => list_with_items(items)}

  defp payload_document(value), do: %{codec: :runic_canonical, schema_version: 1, value: value}

  defp digest_hex(value) do
    %Runic.Identity{digest: digest} = RunicFact.new(value: value, ancestry: {:node, "parent"}).payload_digest
    Elixir.Base.encode16(digest, case: :lower)
  end

  # A fact value of `keys` keys, each field small: over the bound as written, so every
  # field is referenced. Says whether the fully referenced document is inside the bound.
  defp fact_bounded_at_keys(keys) do
    value = Map.new(1..keys, fn key -> {:"day#{key}", list_with_items(8)} end)
    refute encodes?(value, @identity_bound)
    localized = Fact.localize(value)

    assert Fact.value(RunicFact.new(value: localized, ancestry: {:node, "parent"})) === value
    assert encodes?(localized, @canonical_limit)
    encodes?(localized, @identity_bound)
  end

  defp encodes?(value, max_items) do
    _ = Canonical.encode!(value, max_items: max_items)
    true
  rescue
    _ -> false
  end
end
