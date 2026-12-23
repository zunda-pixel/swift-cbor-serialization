public import CBOR
public import Serialization

/// Reads CBOR into values that conform to `CommonDeserializable`.
///
/// The bytes are decoded to a ``CBOR`` value first, so everything swift-cbor rejects
/// is rejected here: input that ends early, lengths beyond the input, nesting deeper
/// than `options.maximumDepth`, and maps that repeat a key.
///
/// How a value is read:
///
/// - A struct reads from a map. Its fields are matched against text keys, and against
///   integer keys by their decimal text, so `@SerializedName("1")` reads the key `1`.
///   Any other key is an error, and so are two keys that are the same name, such as
///   `1` and `"1"`. A field with a `@DeserializationAlias` can still be named twice,
///   once by each name: it gets the value whose name sorts last by its bytes.
/// - A dictionary reads from a map whose keys are text, numbers, byte strings,
///   booleans or `null`. Keys that would be equal in the dictionary are an error: two
///   spellings of one text, or an integer and a floating-point number of one value.
/// - An enum reads from a map of one entry: the name of the case, then a map of its
///   associated values.
/// - `nil` reads from `null`.
/// - Bytes are read with ``CBORByteString`` from a byte string. `[UInt8]` on its own
///   reads from an array of integers.
/// - Integers read from integers that fit the type. `Double` and `Float` read from
///   floating-point numbers and integers they hold exactly. Nothing is rounded.
/// - A tagged item is an error wherever a plain value is expected.
public struct CBORDeserializer: Sendable {
  /// How the bytes are decoded to a ``CBOR`` value. A map that repeats a key is an
  /// error whatever `rejectDuplicateMapKeys` says.
  public var options: CBORDecodingOptions

  /// How deep structs, dictionaries, arrays and enums may nest in the value being
  /// read. Each level is a call into the type's own `deserialize`, so this bounds the
  /// call stack that input can make a recursive type use.
  public var maximumNestingDepth: Int

  public init(
    options: CBORDecodingOptions = .default,
    maximumNestingDepth: Int = 128
  ) {
    self.options = options
    self.maximumNestingDepth = maximumNestingDepth
  }

  /// Reads a value from bytes that hold exactly one CBOR data item.
  public func deserialize<T: CommonDeserializable & ~Copyable>(
    _ type: T.Type = T.self,
    from bytes: Span<UInt8>
  ) throws(DeserializationError) -> T {
    // A map that repeats a key has no one meaning, so it is never read.
    var options = options
    options.rejectDuplicateMapKeys = true
    let value: CBOR
    do {
      value = try CBOR.decode(bytes, options: options)
    } catch let error as CBORError {
      throw .dataCorrupted(
        sourceLocation: .init(byteOffset: error.offset),
        message: error.description
      )
    } catch {
      throw .dataCorrupted(message: "Invalid CBOR")
    }
    return try deserialize(type, from: value)
  }

  /// Reads a value from bytes that hold exactly one CBOR data item.
  public func deserialize<T: CommonDeserializable & ~Copyable>(
    _ type: T.Type = T.self,
    from bytes: [UInt8]
  ) throws(DeserializationError) -> T {
    try deserialize(type, from: bytes.span)
  }

  /// Reads a value from a decoded ``CBOR`` value.
  public func deserialize<T: CommonDeserializable & ~Copyable>(
    _ type: T.Type = T.self,
    from value: CBOR
  ) throws(DeserializationError) -> T {
    try T.deserialize(
      from: CBORValueDeserializer(
        value: value,
        remainingDepth: maximumNestingDepth,
        structurePath: StructurePath([])
      )
    )
  }
}

/// Reads one ``CBOR`` value.
struct CBORValueDeserializer: CommonDeserializer {
  typealias DictionaryDeserializer = MapDeserializer

  let value: CBOR
  /// How many more levels of structs, dictionaries, arrays and enums may open.
  let remainingDepth: Int
  let structurePath: StructurePath

  func mismatch(_ expected: String) -> DeserializationError {
    .typeMismatch(expected: expected, found: value.kind, at: structurePath)
  }

  /// The depth left for the children of a container opened here.
  func descend() throws(DeserializationError) -> Int {
    guard remainingDepth > 0 else {
      throw .dataCorrupted(at: structurePath, message: "Nested too deeply")
    }
    return remainingDepth - 1
  }

  // MARK: Scalars

  func deserialize(_: Bool.Type) throws(DeserializationError) -> Bool {
    guard case .bool(let bool) = value else { throw mismatch("Bool") }
    return bool
  }

  func integer<T: FixedWidthInteger>(_: T.Type) throws(DeserializationError) -> T {
    let result: T?
    switch value {
    case .unsignedInt(let number):
      result = T(exactly: number)
    case .negativeInt(let argument):
      // The item is -1 - argument, which fits in `Int64` when the argument does.
      result = Int64(exactly: argument).flatMap { T(exactly: -1 - $0) }
    default:
      throw mismatch("integer")
    }
    guard let result else {
      throw .dataCorrupted(at: structurePath, message: "Integer does not fit in \(T.bitWidth) bits")
    }
    return result
  }

  func deserialize(_ type: Int.Type) throws(DeserializationError) -> Int { try integer(type) }
  func deserialize(_ type: Int8.Type) throws(DeserializationError) -> Int8 { try integer(type) }
  func deserialize(_ type: Int16.Type) throws(DeserializationError) -> Int16 { try integer(type) }
  func deserialize(_ type: Int32.Type) throws(DeserializationError) -> Int32 { try integer(type) }
  func deserialize(_ type: Int64.Type) throws(DeserializationError) -> Int64 { try integer(type) }
  func deserialize(_ type: UInt.Type) throws(DeserializationError) -> UInt { try integer(type) }
  func deserialize(_ type: UInt8.Type) throws(DeserializationError) -> UInt8 { try integer(type) }
  func deserialize(_ type: UInt16.Type) throws(DeserializationError) -> UInt16 { try integer(type) }
  func deserialize(_ type: UInt32.Type) throws(DeserializationError) -> UInt32 { try integer(type) }
  func deserialize(_ type: UInt64.Type) throws(DeserializationError) -> UInt64 { try integer(type) }

  func deserialize(_: Int128.Type) throws(DeserializationError) -> Int128 {
    switch value {
    case .unsignedInt(let number): Int128(number)
    case .negativeInt(let argument): -1 - Int128(argument)
    default: throw mismatch("integer")
    }
  }

  func deserialize(_: UInt128.Type) throws(DeserializationError) -> UInt128 {
    UInt128(try integer(UInt64.self))
  }

  func deserialize(_: Double.Type) throws(DeserializationError) -> Double {
    if let double = value.doubleValue { return double }
    let exact: Double?
    switch value {
    case .unsignedInt(let number): exact = Double(exactly: number)
    // The item is -1 - argument, which has a magnitude of up to 2^64.
    case .negativeInt(let argument): exact = Double(exactly: UInt128(argument) + 1).map { -$0 }
    default: throw mismatch("number")
    }
    guard let exact else {
      throw .dataCorrupted(at: structurePath, message: "Integer is not exact as a Double")
    }
    return exact
  }

  func deserialize(_: Float.Type) throws(DeserializationError) -> Float {
    switch value {
    case .float(let float):
      return float
    case .half, .double:
      guard let double = value.doubleValue else { throw mismatch("number") }
      let float = Float(double)
      // CBOR says how wide a number is, so one that a `Float` cannot hold is not
      // rounded to fit. NaN is never equal to itself.
      guard Double(float) == double || double.isNaN else {
        throw .dataCorrupted(at: structurePath, message: "Number is not exact as a Float")
      }
      return float
    default:
      let double = try deserialize(Double.self)
      guard let float = Float(exactly: double) else {
        throw .dataCorrupted(at: structurePath, message: "Integer is not exact as a Float")
      }
      return float
    }
  }

  func deserialize(_: String.Type) throws(DeserializationError) -> String {
    guard case .textString(let string) = value else { throw mismatch("text string") }
    return string
  }

  @_lifetime(immortal)
  func deserializeString<V: DeserializationStringVisitor & ~Copyable & ~Escapable>(
    _ visitor: borrowing V
  ) throws(DeserializationError) -> V.DeserializedValue {
    try visitor.visitString(try deserialize(String.self))
  }

  func deserializeNil() throws(DeserializationError) -> Bool {
    value.isNull
  }

  @_lifetime(immortal)
  func deserializeBytes<V: DeserializationBytesVisitor & ~Copyable & ~Escapable>(
    _ visitor: borrowing V
  ) throws(DeserializationError) -> V.DeserializedValue {
    guard case .byteString(let bytes) = value else { throw mismatch("byte string") }
    return try visitor.visitBytes(bytes.span.bytes)
  }

  /// Nothing to do: the value is already decoded, and a value that is skipped opens
  /// no container.
  func skip() throws(DeserializationError) {}

  // MARK: Containers

  func beginStruct() throws(DeserializationError) -> StructDeserializer {
    guard case .map(let map) = value else { throw mismatch("map") }
    return try StructDeserializer(
      map: map,
      remainingDepth: try descend(),
      structurePath: structurePath
    )
  }

  func beginDictionary() throws(DeserializationError) -> MapDeserializer {
    guard case .map(let map) = value else { throw mismatch("map") }
    return try MapDeserializer(
      map: map,
      remainingDepth: try descend(),
      structurePath: structurePath
    )
  }

  func beginArray() throws(DeserializationError) -> ArrayDeserializer {
    guard case .array(let array) = value else { throw mismatch("array") }
    return ArrayDeserializer(
      array: array,
      remainingDepth: try descend(),
      structurePath: structurePath
    )
  }

  // MARK: Any value

  var supportsDeserializeAny: Bool { true }

  @_lifetime(immortal)
  func deserializeAny<V: CommonDeserializationVisitor>(
    _ visitor: V
  ) throws(DeserializationError) -> V.DeserializedValue {
    switch value {
    case .unsignedInt(let number):
      if let signed = Int64(exactly: number) { return try visitor.visit(signed) }
      return try visitor.visit(number)
    case .negativeInt(let argument):
      if let signed = Int64(exactly: argument) { return try visitor.visit(-1 - signed) }
      return try visitor.visit(-1 - Int128(argument))
    case .byteString(let bytes):
      return try visitor.visitBytes(bytes.span.bytes)
    case .textString(let string):
      return try visitor.visitString(string)
    case .array:
      var deserializer = try beginArray()
      return try visitor.visit(deserializer: &deserializer)
    case .map:
      var deserializer = try beginDictionary()
      return try visitor.visit(deserializer: &deserializer)
    case .bool(let bool):
      return try visitor.visit(bool)
    case .null:
      return try visitor.visitNone()
    case .float(let float):
      return try visitor.visit(float)
    case .half, .double:
      guard let double = value.doubleValue else { throw mismatch("number") }
      return try visitor.visit(double)
    default:
      throw .unsupportedType(value.kind, at: structurePath)
    }
  }
}

// MARK: - Containers

extension CBORValueDeserializer {
  struct FieldDeserializer: CommonFieldDeserializer {
    let name: String

    func deserialize<T: DeserializationField>(_: T.Type) throws(DeserializationError) -> T {
      try T.field(for: name)
    }

    func matches(_ field: some DeserializationField) -> Bool {
      field.matches(name)
    }
  }

  /// Reads a map as the fields of a struct, or as the case of an enum.
  struct StructDeserializer: CommonStructDeserializer, ~Copyable {
    typealias ValueDeserializer = CBORValueDeserializer

    let fields: [(name: String, value: CBOR)]
    var position = 0
    /// The field whose value `nextValue()` returns.
    var pending: Int?
    let remainingDepth: Int
    let structurePath: StructurePath

    var capacityHint: Int? { fields.count }

    init(
      map: [CBOR: CBOR],
      remainingDepth: Int,
      structurePath: StructurePath
    ) throws(DeserializationError) {
      var fields: [(name: String, value: CBOR)] = []
      fields.reserveCapacity(map.count)
      // Fields are matched as `String` compares, so two keys that are different CBOR
      // but equal strings, such as 1 and "1" or two normalizations of one text, would
      // both be read as the same field. Which of them won would depend on the order
      // of a dictionary.
      var names: Set<String> = []
      names.reserveCapacity(map.count)
      for (key, value) in map {
        let name: String
        switch key {
        case .textString(let text): name = text
        case .unsignedInt(let number): name = String(number)
        case .negativeInt(let argument): name = "-" + String(UInt128(argument) + 1)
        default:
          throw .typeMismatch(expected: "text or integer key", found: key.kind, at: structurePath)
        }
        guard names.insert(name).inserted else {
          throw .dataCorrupted(
            at: structurePath,
            message: "More than one key names the same field"
          )
        }
        fields.append((name, value))
      }
      // In the order of the names' bytes, not of a dictionary, which changes from
      // run to run. The order shows when a field has aliases and the input holds
      // more than one of its names: generated code keeps the last it is given.
      fields.sort { $0.name.utf8.lexicographicallyPrecedes($1.name.utf8) }
      self.fields = fields
      self.remainingDepth = remainingDepth
      self.structurePath = structurePath
    }

    func valueDeserializer(at index: Int) -> CBORValueDeserializer {
      CBORValueDeserializer(
        value: fields[index].value,
        remainingDepth: remainingDepth,
        structurePath: structurePath.appending(fields[index].name)
      )
    }

    mutating func nextKey() throws(DeserializationError) -> String? {
      guard position < fields.count else { return nil }
      pending = position
      position += 1
      return fields[position - 1].name
    }

    mutating func nextField() throws(DeserializationError) -> FieldDeserializer? {
      guard let name = try nextKey() else { return nil }
      return FieldDeserializer(name: name)
    }

    mutating func nextValue() throws(DeserializationError) -> CBORValueDeserializer {
      guard let index = pending else {
        throw .custom("nextValue() must follow nextField() or nextKey()", at: structurePath)
      }
      pending = nil
      return valueDeserializer(at: index)
    }

    mutating func expectField(
      required: Bool,
      matchingClosure: (UTF8Span) -> Bool
    ) throws(DeserializationError) -> CBORValueDeserializer? {
      guard position < fields.count, matchingClosure(fields[position].name.utf8Span) else {
        return nil
      }
      position += 1
      pending = nil
      return valueDeserializer(at: position - 1)
    }

    consuming func finish() throws(DeserializationError) {}
  }

  /// Reads a map as a dictionary, whose keys are any CBOR.
  struct MapDeserializer: CommonDictionaryDeserializer, ~Copyable {
    typealias KeyDeserializer = CBORValueDeserializer
    typealias ValueDeserializer = CBORValueDeserializer

    let map: [CBOR: CBOR]
    var index: [CBOR: CBOR].Index
    /// The value `nextValue()` returns.
    var pending: CBOR?
    let remainingDepth: Int
    let structurePath: StructurePath

    var capacityHint: Int? { map.count }

    init(
      map: [CBOR: CBOR],
      remainingDepth: Int,
      structurePath: StructurePath
    ) throws(DeserializationError) {
      // Keys that differ as CBOR can still become one key of the dictionary: two
      // spellings of one text are equal as `String`, and 1 and 1.0 are equal as
      // `Double`. The dictionary would keep whichever came last, in an order that
      // changes from run to run, so such a map is refused. Only keys with no parts
      // are read, so that these two checks are all there is to check.
      var texts: Set<String> = []
      var integers: Set<Double> = []
      var floats: Set<Double> = []
      for key in map.keys {
        switch key {
        case .textString(let text):
          guard texts.insert(text).inserted else {
            throw .dataCorrupted(at: structurePath, message: "Two keys are the same text")
          }
        case .unsignedInt(let number):
          if let double = Double(exactly: number) { integers.insert(double) }
        case .negativeInt(let argument):
          if let double = Double(exactly: UInt128(argument) + 1) { integers.insert(-double) }
        case .half, .float, .double:
          if let double = key.doubleValue { floats.insert(double) }
        case .byteString, .bool, .null, .undefined:
          break
        default:
          throw .typeMismatch(expected: "key without parts", found: key.kind, at: structurePath)
        }
      }
      guard integers.isDisjoint(with: floats) else {
        throw .dataCorrupted(at: structurePath, message: "Two keys are the same number")
      }
      self.map = map
      self.index = map.startIndex
      self.remainingDepth = remainingDepth
      self.structurePath = structurePath
    }

    mutating func nextKeyDeserializer() throws(DeserializationError) -> CBORValueDeserializer? {
      guard index < map.endIndex else { return nil }
      let (key, value) = map[index]
      index = map.index(after: index)
      pending = value
      return CBORValueDeserializer(
        value: key,
        remainingDepth: remainingDepth,
        structurePath: structurePath
      )
    }

    mutating func nextValue() throws(DeserializationError) -> CBORValueDeserializer {
      guard let value = pending else {
        throw .custom(
          "nextValue() must follow nextKeyDeserializer() or nextKey()",
          at: structurePath
        )
      }
      pending = nil
      return CBORValueDeserializer(
        value: value,
        remainingDepth: remainingDepth,
        structurePath: structurePath
      )
    }

    consuming func finish() throws(DeserializationError) {}
  }

  struct ArrayDeserializer: CommonArrayDeserializer, ~Copyable {
    typealias ElementDeserializer = CBORValueDeserializer

    let array: [CBOR]
    var position = 0
    let remainingDepth: Int
    let structurePath: StructurePath

    var capacityHint: Int? { array.count }

    init(
      array: [CBOR],
      remainingDepth: Int,
      structurePath: StructurePath
    ) {
      self.array = array
      self.remainingDepth = remainingDepth
      self.structurePath = structurePath
    }

    mutating func nextElement() throws(DeserializationError) -> CBORValueDeserializer? {
      guard position < array.count else { return nil }
      position += 1
      return CBORValueDeserializer(
        value: array[position - 1],
        remainingDepth: remainingDepth,
        structurePath: structurePath.appending(index: position - 1)
      )
    }

    consuming func finish() throws(DeserializationError) {}
  }
}

extension CBOR {
  /// What kind of item this is, for an error. Not the item itself, which may be large
  /// and is the sender's to choose.
  var kind: String {
    switch self {
    case .unsignedInt, .negativeInt: "integer"
    case .byteString: "byte string"
    case .textString: "text string"
    case .array: "array"
    case .map: "map"
    case .tagged: "tagged item"
    case .bool: "boolean"
    case .null: "null"
    case .undefined: "undefined"
    case .half, .float, .double: "floating-point number"
    default: "simple value"
    }
  }
}
