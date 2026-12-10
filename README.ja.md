# schema_splint

schema_splint は、OpenAPI の定義を、今ある Ruby のコードに RBS として被せます。
Ruby のコードは書きません。

ほかのサービスを呼ぶコードは、今のままにしておけます。
`with_indifferent_access` の Hash を `method_missing` で何でも読めるようにしたモデルも、そのままで構いません。
schema_splint は spec を RBS に書き出し、同じ RBS ファイルを両側から検査します。

- **コードの側**: Steep が、すべての読み取りを spec に照らします。spec に無い名前やキー、nil かもしれない値、型の違う使い方をエラーにします。
- **データの側**: `SchemaSplint::Conform` が、テストの偽データ、記録した返事、本番の返事を、実行時に同じ RBS に照らします。違いは JSON のパス付きで出します。

## 入れ方

`gem install schema_splint` で入れるか、Gemfile の development グループに `gem "schema_splint"` を足します。
Ruby 3.3 以上で動きます。
コードの側の検査には Steep が要ります。

## 使い方

1. `schema-splint rbs --spec shop.openapi.yaml --module Shop::Contract --out sig/shop_contract.rbs` で、スキーマごとに interface とレコード型を書き出します。
2. 今のコードに足す RBS は、クライアントが返すものの型だけです(例: `def self.order: (String id) -> Contract::_Order`)。
3. Steep が、spec が約束していない読み取りを全部エラーにします。
4. `SchemaSplint::Conform` や `schema-splint conform` で、データを同じ RBS に照らします。

5. `Conform` は、オブジェクトそのものも interface に照らせます(`contract.problems(ApiObject.new(body), "Shop::Contract::_Order")`)。
   読み手をすべて呼び、`[]` をすべてのキーで呼ぶので、モデル自身の名前の変換や包み方が実際に動きます。
   呼び出しが例外を上げたら、その場所のパス付きで報告します。
   Steep は「クライアントが `_Order` を返す」という 1 行の RBS を信じるだけなので、その 1 行が本当かをここで確かめます。
6. `contract.answers(object, "Shop::Contract::_Order")` は、読み手ごとに、`def` で答えるか、`method_missing` だけで答えるか、答えないかを返します。
   `method_missing` だけで答える読み手は、アプリの中に `def` がありません。
   `def shipped_at` で検索すると、interface を書いた sig/ の RBS で見つかります。

オブジェクトは、キーが無いときも値が null のときも nil を返します。
そのため、必須の項目が無いことは、型が nil を許さないときだけ報告されます。


interface は、クラスではなくメソッドで型を見ます。
そのため、今のモデルのクラスは変えずに済み、そのクラス用の RBS も要りません。
`--check` を付けて CI で動かすと、spec が変わったときに気づけます。
