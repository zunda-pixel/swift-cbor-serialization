import CBOR
import CBORSerialization
import Serialization

// The checks, shared by the Swift Testing suite and by the program that runs them in
// Embedded Swift, where Swift Testing is not available.

@CommonSerializable
@CommonDeserializable
struct Point: Equatable {
  let x: Int
  let y: Int
}

@CommonSerializable
@CommonDeserializable
enum Shape: Equatable {
  case point
  case circle(radius: Double)
  case box(width: Int, height: Int)
}

@CommonSerializable
@CommonDeserializable
struct Reading: Equatable {
  let sensor: String
  @SerializedName("v") let value: Double?
  @SerializeBy(CBORByteString()) let payload: [UInt8]
  let samples: [Int32]
  let labels: [Int: String]
  let shape: Shape
}

/// A COSE key, whose labels are integers.
@CommonSerializable
@CommonDeserializable
struct Key: Equatable {
  @SerializedName("1") let type: Int
  @SerializedName("-1") let curve: Int
  @SerializedName("-2") @SerializeBy(CBORByteString()) let x: [UInt8]
}

@CommonSerializable
@CommonDeserializable
struct Tree: Equatable {
  let children: [Tree]
}

@CommonSerializable
@CommonDeserializable
struct Numbers: Equatable {
  let int8: Int8
  let int64: Int64
  let int128: Int128
  let uint64: UInt64
  let uint128: UInt128
  let float: Float
  let double: Double
}

@CommonSerializable
@CommonDeserializable
struct Plain: Equatable {
  let bytes: [UInt8]
}

@CommonSerializable
@CommonDeserializable
struct Aliased: Equatable {
  @DeserializationAlias("b") let a: Int
}

@CommonSerializable
@CommonDeserializable
struct Blob: Equatable {
  @SerializeBy(CBORByteString()) let bytes: [UInt8]
}

/// What a check found wrong.
struct Expectations {
  var failures: [String] = []

  mutating func expect(
    _ condition: Bool,
    _ what: String
  ) {
    if !condition { failures.append(what) }
  }
}

struct Check: Sendable {
  let name: String
  let run: @Sendable (inout Expectations) -> Void
}

let reading = Reading(
  sensor: "kitchen",
  value: 21.5,
  payload: [0xde, 0xad, 0xbe, 0xef],
  samples: [-1, 0, .max],
  labels: [1: "one", -7: "minus seven"],
  shape: .circle(radius: 1.5)
)

func read<T: CommonDeserializable>(
  _ type: T.Type,
  _ bytes: [UInt8],
  with deserializer: CBORDeserializer = CBORDeserializer()
) -> T? {
  try? deserializer.deserialize(type, from: bytes)
}

func read<T: CommonDeserializable>(
  _ type: T.Type,
  _ value: CBOR
) -> T? {
  try? CBORDeserializer().deserialize(type, from: value)
}

func written(_ value: some CommonSerializable) -> [UInt8]? {
  try? CBORSerializer().serialize(value)
}

/// A tree whose only leaf is `depth` structs down.
func tree(depth: Int) -> CBOR {
  var value: CBOR = ["children": []]
  for _ in 0..<depth {
    value = ["children": [value]]
  }
  return value
}

/// SplitMix64, so that a failure can be run again.
struct SeededGenerator {
  var state: UInt64

  mutating func next() -> UInt64 {
    state &+= 0x9e37_79b9_7f4a_7c15
    var z = state
    z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
    z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
    return z ^ (z >> 31)
  }

  mutating func next(below bound: Int) -> Int {
    Int(next() % UInt64(bound))
  }
}

let checks: [Check] = [
  Check(name: "A struct round trips") { t in
    let bytes = written(reading)
    t.expect(bytes != nil, "serializes")
    t.expect(bytes.flatMap { read(Reading.self, $0) } == reading, "reads back")

    let empty = Reading(
      sensor: "",
      value: nil,
      payload: [],
      samples: [],
      labels: [:],
      shape: .point
    )
    t.expect(written(empty).flatMap { read(Reading.self, $0) } == empty, "empty values read back")

    let box = Shape.box(width: 3, height: -4)
    t.expect(written(box).flatMap { read(Shape.self, $0) } == box, "enum reads back")
  },

  Check(name: "The bytes are the ones swift-cbor writes") { t in
    // {"x": 1, "y": -2}
    t.expect(written(Point(x: 1, y: -2)) == [0xa2, 0x61, 0x78, 0x01, 0x61, 0x79, 0x21], "struct")

    let value = try? CBORSerializer().serializeValue(reading)
    t.expect(value?["sensor"] == "kitchen", "text")
    t.expect(value?["v"] == .double(21.5), "renamed field")
    t.expect(value?["payload"] == .byteString([0xde, 0xad, 0xbe, 0xef]), "byte string")
    t.expect(value?["samples"] == [-1, 0, 2_147_483_647], "array")
    t.expect(value?["labels"] == .map([1: "one", -7: "minus seven"]), "integer keys")
    t.expect(value?["shape"] == ["circle": ["radius": .double(1.5)]], "enum case")

    t.expect(
      (try? CBORSerializer().serializeValue(Shape.point)) == ["point": .map([:])],
      "bare case"
    )
    t.expect(
      (try? CBORSerializer().serializeValue(Plain(bytes: [1, 2]))) == ["bytes": [1, 2]],
      "plain bytes"
    )
    t.expect(
      (try? CBORSerializer().serializeValue(Float(1.5))) == .float(1.5),
      "float keeps its width"
    )
    t.expect((try? CBORSerializer().serializeValue(Int?.none)) == .null, "nil")
  },

  Check(name: "Integer keys name fields") { t in
    // {1: 2, -1: 1, -2: h'aabb'}
    let bytes: [UInt8] = [0xa3, 0x01, 0x02, 0x20, 0x01, 0x21, 0x42, 0xaa, 0xbb]
    t.expect(read(Key.self, bytes) == Key(type: 2, curve: 1, x: [0xaa, 0xbb]), "reads")

    // The same field named twice, once by each kind of key.
    let twice: CBOR = .map([1: 2, "1": 3, -1: 1, -2: .byteString([])])
    t.expect(read(Key.self, twice) == nil, "1 and \"1\"")

    let other: CBOR = .map([1: 2, -1: 1, -2: .byteString([]), .bool(true): 0])
    t.expect(read(Key.self, other) == nil, "a key that is neither text nor integer")
  },

  Check(name: "Numbers are read only where they fit") { t in
    let numbers = Numbers(
      int8: .min,
      int64: .min,
      int128: -1 - Int128(UInt64.max),
      uint64: .max,
      uint128: UInt128(UInt64.max),
      float: 0.1,
      double: -.infinity
    )
    t.expect(written(numbers).flatMap { read(Numbers.self, $0) } == numbers, "edges read back")
    t.expect(written(Int128(UInt64.max) + 1) == nil, "above 64 bits")
    t.expect(written(-2 - Int128(UInt64.max)) == nil, "below -2^64")
    t.expect(written(UInt128(UInt64.max) + 1) == nil, "unsigned above 64 bits")

    let most = CBOR.unsignedInt(.max)
    let least = CBOR.negativeInt(.max)
    t.expect(read(UInt64.self, most) == .max, "UInt64.max")
    t.expect(read(Int64.self, most) == nil, "UInt64.max as Int64")
    t.expect(read(Int.self, most) == nil, "UInt64.max as Int")
    t.expect(read(Int128.self, least) == -1 - Int128(UInt64.max), "-2^64")
    t.expect(read(Int64.self, least) == nil, "-2^64 as Int64")
    t.expect(read(UInt8.self, -1) == nil, "negative as unsigned")
    t.expect(read(Int8.self, 128) == nil, "128 as Int8")
    t.expect(read(Int8.self, -128) == -128, "-128 as Int8")

    // One past what a 32-bit `Int` holds, on either side.
    let wide = MemoryLayout<Int>.size == 8
    t.expect((read(Int.self, 2_147_483_648) != nil) == wide, "2^31 as Int")
    t.expect((read(Int.self, .negativeInt(2_147_483_648)) != nil) == wide, "-2^31 - 1 as Int")
    t.expect(read(Int.self, 2_147_483_647) == 2_147_483_647, "2^31 - 1 as Int")
    t.expect(read(Int.self, .negativeInt(2_147_483_647)) == -2_147_483_648, "-2^31 as Int")
    t.expect((read(UInt.self, 4_294_967_296) != nil) == wide, "2^32 as UInt")

    t.expect(read(Double.self, 3) == 3, "integer as Double")
    t.expect(read(Double.self, 9_007_199_254_740_993) == nil, "2^53 + 1 as Double")
    t.expect(read(Double.self, least) == -18_446_744_073_709_551_616, "-2^64 as Double")
    t.expect(read(Float.self, .double(1e300)) == nil, "1e300 as Float")
    t.expect(read(Float.self, .double(.infinity)) == .infinity, "infinity as Float")
    t.expect(read(Float.self, 16_777_217) == nil, "2^24 + 1 as Float")
    t.expect(read(Int.self, .double(1)) == nil, "floating point as integer")
  },

  Check(name: "Values of the wrong kind are errors") { t in
    t.expect(read(Point.self, ["x": "1", "y": 2]) == nil, "text for an integer")
    t.expect(read(Point.self, ["x": 1]) == nil, "missing field")
    t.expect(read(Point.self, [1, 2]) == nil, "array for a struct")
    t.expect(
      read(Point.self, ["x": 1, "y": 2, "z": [1, [2]]]) == Point(x: 1, y: 2),
      "unknown field"
    )
    t.expect(read(Point.self, ["x": .tagged(2, 1), "y": 2]) == nil, "tagged item")
    t.expect(read(String.self, .byteString([0x61])) == nil, "byte string for text")
    t.expect(read(Plain.self, ["bytes": .byteString([1])]) == nil, "byte string for an array")
    t.expect(read(Key.self, .map([1: 2, -1: 1, -2: [1, 2]])) == nil, "array for a byte string")
    t.expect(read(Int?.self, .null) == .some(nil), "null")
    t.expect(read(Int.self, .null) == nil, "null for an integer")
    t.expect(read(Bool.self, .undefined) == nil, "undefined")

    t.expect(read(Shape.self, ["triangle": .map([:])]) == nil, "unknown case")
    t.expect(
      read(Shape.self, ["point": .map([:]), "circle": ["radius": .double(1)]]) == nil,
      "two cases"
    )
    t.expect(read(Shape.self, .map([:])) == nil, "no case")
    t.expect(read(Shape.self, "point") == nil, "text for a case")
    t.expect(read(Shape.self, ["circle": .map([:])]) == nil, "case without its values")
  },

  Check(name: "Input that ends early is an error") { t in
    guard let bytes = written(reading) else { return t.expect(false, "serializes") }
    for count in 0..<bytes.count {
      t.expect(read(Reading.self, Array(bytes[..<count])) == nil, "prefix of \(count) bytes")
    }
    t.expect(read(Reading.self, bytes + [0x00]) == nil, "trailing byte")
  },

  Check(name: "Lengths beyond the input are errors") { t in
    // 2^64 - 1, 2^32 and 2^32 - 1: more than the input holds, and the first two more
    // than a 32-bit `Int` holds.
    let counts: [[UInt8]] = [
      [0x1b] + Array(repeating: 0xff, count: 8),
      [0x1b, 0, 0, 0, 1, 0, 0, 0, 0],
      [0x1a, 0xff, 0xff, 0xff, 0xff],
    ]
    for count in counts {
      // The same count on a byte string, an array and a map, each read as the type
      // that expects it.
      let bytes = [0xa1, 0x65, 0x62, 0x79, 0x74, 0x65, 0x73, 0x40 | count[0]] + count.dropFirst()
      t.expect(read(Blob.self, bytes) == nil, "byte string")
      t.expect(read([UInt8].self, [0x80 | count[0]] + count.dropFirst() + [0x00]) == nil, "array")
      t.expect(
        read([Int: Int].self, [0xa0 | count[0]] + count.dropFirst() + [0x00, 0x00]) == nil,
        "map"
      )
    }
    t.expect(
      read(Blob.self, [0xa1, 0x65, 0x62, 0x79, 0x74, 0x65, 0x73, 0x41, 0x07]) == Blob(bytes: [7]),
      "a true length"
    )
  },

  Check(name: "Repeated keys are errors") { t in
    // {"x": 1, "x": 2, "y": 3}
    let repeated: [UInt8] = [0xa3, 0x61, 0x78, 0x01, 0x61, 0x78, 0x02, 0x61, 0x79, 0x03]
    t.expect(read(Point.self, repeated) == nil, "same key twice")
    t.expect(read([String: Int].self, repeated) == nil, "same key twice in a dictionary")

    // Two spellings of one text: U+00E9, and "e" with U+0301. They are different keys
    // to CBOR and the same `String`.
    let spellings: CBOR = .map([
      "x": 1,
      "y": 2,
      .textString("\u{e9}"): 0,
      .textString("e\u{301}"): 0,
    ])
    t.expect(read(Point.self, spellings) == nil, "two spellings of one name")
  },

  Check(name: "Nesting is bounded") { t in
    // Each level of the tree is a struct and an array.
    // 128 containers are the limit, and an array around them is one more.
    t.expect(read(Tree.self, tree(depth: 63)) != nil, "at the limit")
    t.expect(read([Tree].self, [tree(depth: 63)]) == nil, "one beyond the limit")
    t.expect(read(Tree.self, tree(depth: 64)) == nil, "beyond the limit")

    let deep = tree(depth: 64).encode()
    t.expect(read(Tree.self, deep) == nil, "beyond the limit, from bytes")
    t.expect(
      read(
        Tree.self,
        deep,
        with: CBORDeserializer(
          options: CBORDecodingOptions(maximumDepth: 200),
          maximumNestingDepth: 200
        )
      ) != nil,
      "limit raised"
    )
    t.expect(
      read(
        Tree.self,
        deep,
        with: CBORDeserializer(
          options: CBORDecodingOptions(maximumDepth: 100),
          maximumNestingDepth: 200
        )
      )
        == nil,
      "decoder's limit lowered"
    )
    t.expect(
      read(Int.self, [0x01], with: CBORDeserializer(maximumNestingDepth: 0)) == 1,
      "a scalar needs no depth"
    )
    t.expect(
      read([Int].self, [0x80], with: CBORDeserializer(maximumNestingDepth: 0)) == nil,
      "an array needs one"
    )

    // As deep as the decoder allows, read as a type that is not nested at all.
    let depth = CBORDecodingOptions.default.maximumDepth
    for level in [[0x81], [0xa1, 0x00], [0xc1]] as [[UInt8]] {
      var deepest: [UInt8] = []
      for _ in 0..<depth { deepest += level }
      t.expect(read(Int.self, deepest + [0x00]) == nil, "the decoder's depth")
    }

    // Opening brackets with nothing after them.
    t.expect(read(Tree.self, Array(repeating: 0x81, count: 100_000)) == nil, "100,000 open arrays")
  },

  Check(name: "Mutated input is read or refused, never a trap") { t in
    guard let original = written(reading) else { return t.expect(false, "serializes") }
    var generator = SeededGenerator(state: 0x5eed)
    var accepted = 0
    for _ in 0..<60_000 {
      var bytes = original
      for _ in 0...generator.next(below: 3) {
        let index = generator.next(below: bytes.count)
        switch generator.next(below: 4) {
        case 0: bytes[index] = UInt8(truncatingIfNeeded: generator.next())
        case 1: bytes[index] ^= 1 << UInt8(generator.next(below: 8))
        case 2: bytes.remove(at: index)
        default: bytes.insert(UInt8(truncatingIfNeeded: generator.next()), at: index)
        }
      }
      guard let value = read(Reading.self, bytes) else { continue }
      accepted += 1
      // Whatever was read can be written, and reads back as the same value. NaN is
      // never equal to itself, so compare the bytes.
      let again = written(value)
      if again == nil || again.flatMap({ read(Reading.self, $0) }).flatMap({ written($0) }) != again
      {
        t.expect(false, "a value that was read does not round trip")
      }
    }
    t.expect(accepted > 1_000, "some mutations are still valid: \(accepted)")
  },

  Check(name: "Keys that would be one key are errors") { t in
    let lenient = CBORDeserializer(options: CBORDecodingOptions(rejectDuplicateMapKeys: false))
    // {"x": 1, "x": 2, "y": 3}
    let repeated: [UInt8] = [0xa3, 0x61, 0x78, 0x01, 0x61, 0x78, 0x02, 0x61, 0x79, 0x03]
    t.expect(
      read(Point.self, repeated, with: lenient) == nil,
      "repeats are refused whatever the options say"
    )

    let spellings: CBOR = .map([.textString("\u{e9}"): 1, .textString("e\u{301}"): 2])
    t.expect(read([String: Int].self, spellings) == nil, "two spellings of one text")
    t.expect(read([Double: Int].self, .map([1: 10, .double(1): 20])) == nil, "1 and 1.0")
    t.expect(read([Double: Int].self, .map([0: 10, .double(-0.0): 20])) == nil, "0 and -0.0")
    t.expect(read([Double: Int].self, .map([-3: 10, .float(-3): 20])) == nil, "-3 and -3.0")
    t.expect(
      read([Double: Int].self, .map([1: 10, .double(2): 20])) == [1: 10, 2: 20],
      "1 and 2.0"
    )
    t.expect(
      read([Float: Int].self, .map([.double(0.1): 10, .float(0.1): 20])) == nil,
      "0.1 at two widths"
    )
    t.expect(read([[Int]: Int].self, .map([[1]: 1])) == nil, "an array as a key")
    t.expect(
      read(Key.self, .map([1: 2, -1: 1, "-1": 1, -2: .byteString([])])) == nil,
      "-1 and \"-1\""
    )

    // A field with an alias takes either name. Given both, it gets the one that
    // sorts last, every time.
    t.expect(read(Aliased.self, ["b": 5]) == Aliased(a: 5), "alias")
    for _ in 0..<20 {
      t.expect(read(Aliased.self, ["a": 1, "b": 2]) == Aliased(a: 2), "both names")
    }

    // Two NaNs are two keys of a dictionary and one key of a CBOR map.
    let quiet = Double(nan: 1, signaling: false)
    t.expect(written([quiet: 1, quiet: 2] as [Double: Int]) == nil, "two NaN keys")
    t.expect(written([1.5: 1, 2.5: 2] as [Double: Int]) != nil, "two different keys")
  },

  Check(name: "Floating-point numbers are not rounded") { t in
    t.expect(read(Float.self, .double(0.5)) == 0.5, "exact")
    t.expect(read(Float.self, .double(0.1)) == nil, "0.1 as Float")
    t.expect(read(Float.self, .double(1e-300)) == nil, "1e-300 as Float")
    t.expect(read(Float.self, .double(.nan))?.isNaN == true, "NaN")
    t.expect(read(Double.self, .float(0.1)) == Double(Float(0.1)), "widening")

    let half = Float16(1.5)
    let value = try? CBORSerializer().serializeValue(half)
    t.expect(value == .half(bitPattern: half.bitPattern), "Float16 keeps its width")
    t.expect(value.flatMap { read(Float16.self, $0) } == half, "Float16 reads back")

    t.expect(read(UInt128.self, -1) == nil, "negative as UInt128")
    t.expect(read(Blob.self, ["bytes": .null]) == nil, "null for a byte string")
  },
]
