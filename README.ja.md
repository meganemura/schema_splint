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

interface は、クラスではなくメソッドで型を見ます。
そのため、今のモデルのクラスは変えずに済み、そのクラス用の RBS も要りません。
`--check` を付けて CI で動かすと、spec が変わったときに気づけます。
