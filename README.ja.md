# schema_splint

schema_splint は OpenAPI の仕様から RBS を生成し、既存の Ruby コードに型情報を追加します。
Ruby コードは生成しません。

外部サービスを呼び出すコードはそのまま使えます。
たとえば、`with_indifferent_access` を適用したハッシュから `method_missing` で任意の名前の値を取り出すモデルも変更する必要はありません。
生成した同じ RBS ファイルを使って、コードとデータの両方を検査できます。

- **コードの検査**では、Steep が値を読み取る箇所をすべて仕様と照合します。
  仕様にない名前やキーの参照、nil になり得る値の扱いの誤り、型に合わない使い方を検出します。
- **データの検査**では、`SchemaSplint::Conform` がテスト用のフィクスチャや、記録済みのレスポンス、実際に受信したレスポンスを実行時に RBS と照合します。
  一致しない箇所ごとに JSON パスを表示します。

## インストール

```
gem install schema_splint
```

または、Gemfile の development グループに `gem "schema_splint"` を追加します。
Ruby 3.3 以降が必要です。
コードの検査には Steep も必要です。

## 仕様から RBS を生成する

```
schema-splint rbs --spec shop.openapi.yaml --module Shop::Contract --out sig/shop_contract.rbs
```

スキーマごとに、次のようなインターフェースとレコード型を生成します。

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

- **インターフェース**は、モデルや、文字列とシンボルのどちらでもキーを指定できるハッシュなど、オブジェクトの型を表します。
  Steep はクラスに関係なくメソッドの定義で判定するため、既存のモデルクラスを変更したり、そのクラス用の RBS を書いたりする必要はありません。
  フィールドごとに snake_case の読み取りメソッドを定義し、キーごとに文字列とシンボルの両方を受け付ける `[]` のオーバーロードを定義します。
- 固定のフィールドがなく、`additionalProperties` で値の型を指定したマップには、名前の有無にかかわらず、`def []: (String) -> String?` のように文字列キーで値を引く型を生成します。
  キーがない場合は nil を返します。
  Conform はハッシュの各要素を検査します。
  `[]` だけを公開するモデルで全要素を検査するには、元のデータを通信時の型と照合してください。
- **レコード型**は、`JSON.parse` が返す通常のハッシュの型を表します。
  キーには通信時の文字列をそのまま使います。
- 省略できるキーは `?`、null を許す値は `T?`、列挙型はリテラルの共用体型で表します。
  列挙型に指定できる値は文字列、整数、真偽値、null です。
  列挙型が空の場合や、RBS のリテラルで表せない値がある場合は、ファイルを書き込む前にエラーを報告します。
  日時も通信時には文字列なので、書式が指定されていても型は `String` のままです。
- 各操作の成功レスポンスの本文ごとに、対応するレコード型に `get_order_200` などの別名を付けます。

CI では同じコマンドに `--check` を付けて実行します。
ファイルは書き換えず、内容が古い場合はエラーになります。
これにより、仕様変更を差分のレビューを経てコードに反映でき、変更によってエラーになる箇所を Steep ですべて確認できます。

## 既存のコードに型情報を追加する

既存のコードに必要な RBS は、クライアントの戻り値の型を示す次の宣言だけです。

```rbs
module Shop
  def self.order: (String id) -> Contract::_Order
end
```

仕様で保証されていない読み取りがあると、Steep が該当箇所をすべて報告します。

```ruby
order = Shop.order("ord_1")
order.payment.amount + 1           # ok
order[:payment][:currency].upcase  # ok
order.delivery_date.upcase         # error: (String | nil) does not have method upcase
order.legacy_flag                  # error: _Order does not have method legacy_flag
order[:legacyFlag]                 # error: no overload of [] takes :legacyFlag
order.payment.amount.upcase        # error: Integer does not have method upcase
```

## データを検査する

```ruby
contract = SchemaSplint::Conform.new("sig")
contract.problems(body, "Shop::Contract::order")
# => [$.payment.amount expected Integer, got "1200", $.status expected "pending" | "paid" | ..., got "lost"]
contract.check!(body, "Shop::Contract::order") # raises SchemaSplint::Conform::Broken
```

文字列キーとシンボルキーのどちらにも対応し、`with_indifferent_access` を適用したハッシュも読み取れます。
レコードでは型に定義されていないキーを無視します。
`Hash[String, Integer]` のようなマップでは、すべてのキーと値を検査します。
文字列キーの代わりに同じ名前のシンボルを使えます。
`$.stock["sku.a"]` は `stock` の中の `sku.a` という1つのキーを指します。

クライアントやテストから呼び出すほか、記録済みのレスポンスも検査できます。

```
schema-splint conform --sig sig --type Shop::Contract::order spec/fixtures/shop/*.json
```

## オブジェクトを検査する

Steep は、クライアントが `Contract::_Order` を返すという RBS の宣言を前提に検査します。
`Conform` を使うと、実際のオブジェクトがこの宣言どおりに動作するかを確かめられます。
オブジェクトとインターフェースを渡すと、すべての読み取りメソッドを呼び出し、各キーを指定して `[]` も呼び出します。
このとき、モデル独自の名前変換やラップ処理も実行されます。

```ruby
contract.problems(ApiObject.new(body), "Shop::Contract::_Order")
# => [$.lines[0].quantity expected an answer, got NoMethodError: undefined method 'quantity' for an instance of ActiveSupport::HashWithIndifferentAccess, ...]
```

この例では、`order["lines"].sum(&:quantity)` は Steep の検査を通ります。
しかし、モデルがネストしたハッシュをラップしても配列内のハッシュはラップしないため、実行時に例外が発生します。
例外が発生すると、その呼び出しのパスが報告されます。
読み取りメソッドと `[]` のパスは、`$.payment.amount` と `$["payment"]["amount"]` のように別々に追跡します。

`answers` を使うと、各読み取りメソッドが `def` で定義されているか、`method_missing` だけで処理されるか、呼び出せないかを確認できます。

```ruby
contract.answers(ApiObject.new(body), "Shop::Contract::_Order")
# => {id: :def, status: :method_missing, payment: :method_missing, ...}
```

`method_missing` だけで処理されるメソッドには、アプリ内に `def` による定義がありません。
`def shipped_at` を検索すると、`sig/` 以下の RBS にあるインターフェースの宣言が見つかります。

オブジェクトはキーがない場合も値が null の場合も nil を返します。
そのため、必須フィールドの欠落が報告されるのは、その型が nil を許さない場合だけです。
