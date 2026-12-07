defmodule Jido.Exec.Fact.LocalValue do
  @moduledoc false

  @enforce_keys [:value, :digest]
  defstruct [:value, :digest]

  @type t :: %__MODULE__{value: term(), digest: binary()}
end

defimpl Runic.Identity.Projectable, for: Jido.Exec.Fact.LocalValue do
  def identity_document(local_value) do
    %{codec: :jido_local_term, digest: local_value.digest}
  end
end

defmodule Jido.Exec.Fact do
  @moduledoc false

  alias Jido.Exec.Fact.LocalValue
  alias Runic.Identity
  alias Runic.Identity.{Canonical, CanonicalError}
  alias Runic.Workflow.Fact
  alias Runic.Workflow.SingleOutput.{Context, Result}

  @local_identity %{jido: %{identity_mode: :local}}
  @max_local_depth 32
  # A fact's identity document is its value while that whole document fits this bound. A
  # larger map keeps its keys and references every field, which costs 8 items per key, so
  # the bound holds for a value map of at most 1_023 keys. 8_192 keeps 12 bounded facts
  # inside Runic.Identity.Canonical's 100_000-item document limit, which is what a Runic
  # Join of one Turn's facts has to satisfy.
  @max_identity_items 8_192

  @doc false
  @spec child(Fact.t(), keyword()) :: Fact.t()
  def child(%Fact{} = parent, opts) do
    parent.value
    |> child_options(parent.meta, opts)
    |> Fact.new()
  end

  defp child_options(input, metadata, opts) do
    if local?(input, metadata) do
      local_options(opts)
    else
      opts
    end
  end

  @doc false
  @spec result(term(), Context.t(), term(), map()) :: Result.t()
  def result(input, context, value, metadata \\ %{}) do
    opts = child_options(input, context.input_metadata, value: value, meta: metadata)
    Result.value(Keyword.fetch!(opts, :value), metadata: Keyword.fetch!(opts, :meta))
  end

  defp local_options(opts) do
    opts
    |> Keyword.update!(:value, &wrap/1)
    |> Keyword.update(:meta, @local_identity, &put_local_identity/1)
  end

  @doc false
  @spec value(Fact.t()) :: term()
  def value(%Fact{value: value}), do: unwrap(value)

  defp local?(_input, %{jido: %{identity_mode: :local}}), do: true
  defp local?(input, _metadata), do: contains_local_value?(input)

  defp put_local_identity(meta) do
    Map.update(meta, :jido, %{identity_mode: :local}, &Map.put(&1, :identity_mode, :local))
  end

  defp wrap(value) do
    rewritten = rewrite(value, 0)

    if identity_fits?(rewritten),
      do: rewritten,
      else: bound_fields(value)
  end

  # A map keeps its keys: Runic projects a component's value, effects and control
  # ports from the fact value, and Jido reads that envelope back. Every field that does
  # not fit the bound becomes one bounded content reference, and every key is rewritten
  # exactly as the in-bound rewrite rewrites it, so a key Runic cannot encode becomes a
  # reference too. A value that is not a map has no such contract, so it becomes one
  # reference as a whole.
  defp bound_fields(value) when is_map(value) and not is_struct(value) do
    bounded = Map.new(value, fn {key, field} -> {rewrite(key, 1), bounded_field(field)} end)

    # Fields that fit on their own kept their structure, so a few of them together can
    # still put the fact over the bound. Then every field becomes a reference, which holds
    # the fact inside the bound and keeps its keys projectable.
    if identity_fits?(bounded), do: bounded, else: referenced_fields(value)
  end

  defp bound_fields(value), do: local_value(value)

  defp referenced_fields(value),
    do: Map.new(value, fn {key, field} -> {rewrite(key, 1), local_value(field)} end)

  defp bounded_field(field) do
    rewritten = rewrite(field, 1)
    if identity_fits?(rewritten), do: rewritten, else: local_value(field)
  end

  # Only exceeding the identity item bound makes a value a reference. Runic's own
  # byte and depth limits, and a value it cannot represent at all, have to fail
  # where they fail today, with their original cause: a durable Turn reports an
  # oversized fact rather than carrying a reference into Agent state.
  defp identity_fits?(value) do
    _ = Canonical.encode!(value, max_items: @max_identity_items)
    true
  rescue
    error in CanonicalError ->
      case error.reason do
        {:limit, :item_count, _} -> false
        _reason -> reraise error, __STACKTRACE__
      end
  end

  defp rewrite(value, _depth)
       when is_nil(value) or is_boolean(value) or is_integer(value) or is_float(value) or
              is_binary(value) or is_atom(value),
       do: value

  defp rewrite(%Identity{} = value, _depth), do: value
  defp rewrite(%LocalValue{} = value, _depth), do: value
  defp rewrite(value, depth) when depth >= @max_local_depth, do: local_value(value)

  defp rewrite(%_{} = value, _depth) do
    if portable_struct?(value), do: value, else: local_value(value)
  end

  defp rewrite(value, depth) when is_list(value) do
    if List.improper?(value),
      do: local_value(value),
      else: Enum.map(value, &rewrite(&1, depth + 1))
  end

  defp rewrite(value, depth) when is_tuple(value) do
    value
    |> Tuple.to_list()
    |> Enum.map(&rewrite(&1, depth + 1))
    |> List.to_tuple()
  end

  defp rewrite(value, depth) when is_map(value) do
    Map.new(value, fn {key, item} -> {rewrite(key, depth + 1), rewrite(item, depth + 1)} end)
  end

  defp rewrite(value, _depth), do: local_value(value)

  @doc false
  @spec unwrap(term()) :: term()
  def unwrap(%LocalValue{value: value}), do: value
  def unwrap(%_{} = value), do: value
  def unwrap([]), do: []
  def unwrap([head | tail]), do: [unwrap(head) | unwrap(tail)]

  def unwrap(value) when is_tuple(value) do
    value
    |> Tuple.to_list()
    |> Enum.map(&unwrap/1)
    |> List.to_tuple()
  end

  def unwrap(value) when is_map(value) do
    Map.new(value, fn {key, item} -> {unwrap(key), unwrap(item)} end)
  end

  def unwrap(value), do: value

  defp contains_local_value?(%LocalValue{}), do: true
  defp contains_local_value?(%_{}), do: false

  defp contains_local_value?(value) when is_list(value),
    do: List.improper?(value) or Enum.any?(value, &contains_local_value?/1)

  defp contains_local_value?(value) when is_tuple(value) do
    value |> Tuple.to_list() |> Enum.any?(&contains_local_value?/1)
  end

  defp contains_local_value?(value) when is_map(value) do
    Enum.any?(value, fn {key, item} ->
      contains_local_value?(key) or contains_local_value?(item)
    end)
  end

  defp contains_local_value?(_value), do: false

  defp portable_struct?(value) do
    Runic.Identity.Projectable.impl_for(value) != Runic.Identity.Projectable.Any
  end

  @doc false
  @spec localize(term()) :: term()
  def localize(value), do: wrap(value)

  @doc false
  @spec local_value(term()) :: LocalValue.t()
  def local_value(value) do
    %LocalValue{
      value: value,
      digest: :crypto.hash(:sha256, :erlang.term_to_binary(value, [:deterministic]))
    }
  end
end
