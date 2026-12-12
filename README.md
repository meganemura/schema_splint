# schema_splint

schema_splint lays an OpenAPI document over existing Ruby code as RBS. It writes no Ruby.

The code that calls another service stays as it is, including a model that answers any name through `method_missing` over a `with_indifferent_access` hash. schema_splint writes the spec as RBS, and the same RBS file is checked from both sides:

- **The code side.** Steep holds every read to the spec: a name or a key the spec does not have, a value that may be nil, a value used as the wrong type.
- **The data side.** `SchemaSplint::Conform` holds a value (a test fixture, a recorded response, a live response) to the same RBS at runtime, and reports each break with its JSON path.

## Install

```
gem install schema_splint
```

Or add `gem "schema_splint"` to the Gemfile's development group. It needs Ruby 3.3 or later, and the code side needs Steep.

## Write the contract

```
schema-splint rbs --spec shop.openapi.yaml --module Shop::Contract --out sig/shop_contract.rbs
```

For each schema it writes an interface and a record:

```rbs
interface _Order
  def status: () -> ("pending" | "paid" | "shipped" | "canceled")
  def payment: () -> _Payment
  def shipped_at: () -> String?
  def []: ("status" | :status) -> ("pending" | "paid" | "shipped" | "canceled")
        | ("payment" | :payment) -> _Payment
        | ("shippedAt" | :shippedAt) -> String?
        # ...
end
type order = { "status" => ("pending" | ...), "payment" => payment, "shippedAt" => String?, ?"deliveryDate" => String, ... }
```

- The **interface** types an object: a model or a hash with indifferent access. Steep checks an interface by its methods, whatever the class, so the existing model class needs no change and no RBS of its own. It has a reader per field (snake_case) and one `[]` overload per key, as a string or a symbol.
- A named or inline map with typed `additionalProperties` and no fixed fields gets a string lookup such as `def []: (String) -> String?`. A missing key returns nil. Conform checks the entries of a hash. For a model that only exposes `[]`, check the underlying data against the wire type to verify every entry.
- The **record** types a plain `JSON.parse` hash, with the wire's own string keys.
- Optional keys are `?`, nullable values are `T?`, enums are literal unions. An enum can contain strings, integers, booleans and null. The command reports an empty enum or a value RBS cannot express as a literal before writing the file. Formats stay `String`: a date-time is a string on the wire.
- An alias per success body of each operation, such as `get_order_200`, names the record of that response.

Run it again with `--check` in CI. It writes nothing and fails when the file is stale, so a spec change reaches the code through a reviewed diff, and Steep then shows every place it breaks.

## Lay it over the code

Say what the client returns. This is the only RBS the existing code needs:

```rbs
module Shop
  def self.order: (String id) -> Contract::_Order
end
```

Steep then reports each read that the contract does not promise:

```ruby
order = Shop.order("ord_1")
order.payment.amount + 1           # ok
order[:payment][:currency].upcase  # ok
order.delivery_date.upcase         # error: (String | nil) does not have method upcase
order.legacy_flag                  # error: _Order does not have method legacy_flag
order[:legacyFlag]                 # error: no overload of [] takes :legacyFlag
order.payment.amount.upcase        # error: Integer does not have method upcase
```

## Hold the data to it

```ruby
contract = SchemaSplint::Conform.new("sig")
contract.problems(body, "Shop::Contract::order")
# => [$.payment.amount expected Integer, got "1200", $.status expected "pending" | "paid" | ..., got "lost"]
contract.check!(body, "Shop::Contract::order") # raises SchemaSplint::Conform::Broken
```

String keys, symbol keys, and `with_indifferent_access` hashes are all read. Records ignore extra fields. For a map such as `Hash[String, Integer]`, Conform checks every key and value. A symbol key can stand for its string name. A path like `$.stock["sku.a"]` refers to one key inside `stock`.

Call it in the client, in tests, or on recorded responses.

```
schema-splint conform --sig sig --type Shop::Contract::order spec/fixtures/shop/*.json
```

## Hold the object to it

Steep trusts the one RBS line that says the client returns `Contract::_Order`. `Conform` checks that line: given an object and an interface, it calls every reader and `[]` with every key, so the model's own name mapping and wrapping run.

```ruby
contract.problems(ApiObject.new(body), "Shop::Contract::_Order")
# => [$.lines[0].quantity expected an answer, got NoMethodError: undefined method 'quantity' for an instance of ActiveSupport::HashWithIndifferentAccess, ...]
```

Here Steep passes `order["lines"].sum(&:quantity)`, but the model wraps a nested hash and not the hashes in an array, so the call raises. A call that raises is reported at its path. The readers and the brackets are followed separately, as `$.payment.amount` and `$["payment"]["amount"]`.

`answers` says how the object answers each reader: with a `def`, only through `method_missing`, or not at all.

```ruby
contract.answers(ApiObject.new(body), "Shop::Contract::_Order")
# => {id: :def, status: :method_missing, payment: :method_missing, ...}
```

A reader that only `method_missing` answers has no `def` in the application. A search for `def shipped_at` finds it in the RBS under `sig/`, where the interface declares it.

An object reads a missing key and a null value the same way, as nil. So a missing required field is reported only when its type does not allow nil.

---

[Japanese](README.ja.md)
