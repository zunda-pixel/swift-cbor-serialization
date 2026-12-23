public import CBOR
public import Serialization

/// Writes values that conform to `CommonSerializable` as CBOR.
///
/// The value becomes a ``CBOR`` value first and is encoded from that, so the bytes
/// are the ones swift-cbor writes: integers and lengths in their shortest form,
/// definite lengths, and map keys in sorted order.
///
/// How a value is written:
///
/// - A struct is a map from the names of its fields, as text, to their values.
/// - A dictionary is a map whose keys are written as its `Key` writes itself, so
///   `[Int: String]` has integer keys.
/// - An enum is a map of one entry: the name of the case, then a map of its
///   associated values, which is empty for a case without any.
/// - `nil` is `null`.
/// - Bytes written with ``CBORByteString`` are a byte string. `[UInt8]` on its own is
///   an array of integers.
/// - `Float16`, `Float` and `Double` keep their width.
public struct CBORSerializer: Sendable {
  public init() {}

  /// The CBOR encoding of a value.
  public func serialize(
    _ value: borrowing some CommonSerializable & ~Copyable
  ) throws(SerializationError) -> [UInt8] {
    try serializeValue(value).encode()
  }

  /// A value as a ``CBOR`` value, to inspect or to put inside another.
  public func serializeValue(
    _ value: borrowing some CommonSerializable & ~Copyable
  ) throws(SerializationError) -> CBOR {
    var root = CBOR.null
    try value.serialize(to: CBORValueSerializer(slot: MutableRef(&root)))
    return root
  }
}

/// Writes one ``CBOR`` value into the place its parent keeps for it.
struct CBORValueSerializer: CommonSerializer, ~Copyable, ~Escapable {
  typealias DictionarySerializer = MapSerializer

  var slot: MutableRef<CBOR>

  /// Empty: nothing here fails in a way that a path would explain.
  var structurePath: StructurePath { StructurePath([]) }

  @_lifetime(copy slot)
  init(slot: consuming MutableRef<CBOR>) {
    self.slot = slot
  }

  consuming func write(_ value: CBOR) {
    slot.value = value
  }

  consuming func integer(_ value: some FixedWidthInteger) throws(SerializationError) {
    if let unsigned = UInt64(exactly: value) {
      write(.unsignedInt(unsigned))
    } else if let signed = Int64(exactly: value) {
      // Negative, as it is not a `UInt64`. The argument of -1 - n is n.
      write(.negativeInt(UInt64(-1 - signed)))
    } else {
      throw .invalidValue("Integer outside the 64 bits of a CBOR integer")
    }
  }

  // MARK: Scalars

  consuming func serializeNil() throws(SerializationError) { write(.null) }
  consuming func serialize(_ bool: Bool) throws(SerializationError) { write(.bool(bool)) }
  consuming func serialize(_ value: Int) throws(SerializationError) { try integer(value) }
  consuming func serialize(_ value: Int8) throws(SerializationError) { try integer(value) }
  consuming func serialize(_ value: Int16) throws(SerializationError) { try integer(value) }
  consuming func serialize(_ value: Int32) throws(SerializationError) { try integer(value) }
  consuming func serialize(_ value: Int64) throws(SerializationError) { try integer(value) }
  consuming func serialize(_ value: Int128) throws(SerializationError) {
    // CBOR's negative integers reach -2^64, one bit past `Int64`.
    if value < 0, let argument = UInt64(exactly: -1 - value) {
      write(.negativeInt(argument))
    } else {
      try integer(value)
    }
  }
  consuming func serialize(_ value: UInt) throws(SerializationError) { try integer(value) }
  consuming func serialize(_ value: UInt8) throws(SerializationError) { try integer(value) }
  consuming func serialize(_ value: UInt16) throws(SerializationError) { try integer(value) }
  consuming func serialize(_ value: UInt32) throws(SerializationError) { try integer(value) }
  consuming func serialize(_ value: UInt64) throws(SerializationError) { try integer(value) }
  consuming func serialize(_ value: UInt128) throws(SerializationError) { try integer(value) }
  consuming func serialize(_ value: Float16) throws(SerializationError) {
    write(.half(bitPattern: value.bitPattern))
  }
  consuming func serialize(_ value: Float) throws(SerializationError) { write(.float(value)) }
  consuming func serialize(_ value: Double) throws(SerializationError) { write(.double(value)) }
  consuming func serialize(_ string: String) throws(SerializationError) {
    write(.textString(string))
  }
  consuming func serializeString(_ span: UTF8Span) throws(SerializationError) {
    write(.textString(String(copying: span)))
  }

  // MARK: Containers

  @_lifetime(copy self)
  consuming func beginBytes(byteCount: Int?) throws(SerializationError) -> BytesSerializer {
    BytesSerializer(slot: slot, byteCount: byteCount)
  }

  @_lifetime(copy self)
  consuming func beginArray(elementCount: Int?) throws(SerializationError) -> ArraySerializer {
    ArraySerializer(slot: slot, elementCount: elementCount)
  }

  @_lifetime(copy self)
  consuming func beginDictionary(pairCount: Int?) throws(SerializationError) -> MapSerializer {
    MapSerializer(slot: slot, pairCount: pairCount)
  }

  @_lifetime(copy self)
  consuming func beginStruct(fieldCount: Int?) throws(SerializationError) -> StructSerializer {
    StructSerializer(slot: slot, fieldCount: fieldCount, enumCase: nil)
  }

  consuming func serializeEnumCase(_ name: UTF8Span) throws(SerializationError) {
    write(.map([.textString(String(copying: name)): .map([:])]))
  }

  @_lifetime(copy self)
  consuming func beginEnumCase(
    _ name: UTF8Span,
    associatedValueCount: Int
  ) throws(SerializationError) -> StructSerializer {
    StructSerializer(slot: slot, fieldCount: associatedValueCount, enumCase: String(copying: name))
  }

  @_lifetime(copy self)
  consuming func beginEnumCase(
    _ field: some SerializationField,
    associatedValueCount: Int
  ) throws(SerializationError) -> StructSerializer {
    let name = field.withUTF8Span { String(copying: $0) }
    return StructSerializer(slot: slot, fieldCount: associatedValueCount, enumCase: name)
  }
}

extension CBORValueSerializer {
  struct BytesSerializer: CommonBytesSerializer, ~Copyable, ~Escapable {
    var slot: MutableRef<CBOR>
    var bytes: [UInt8] = []

    @_lifetime(copy slot)
    init(
      slot: consuming MutableRef<CBOR>,
      byteCount: Int?
    ) {
      self.slot = slot
      bytes.reserveCapacity(byteCount ?? 0)
    }

    mutating func serialize(_ byte: UInt8) throws(SerializationError) {
      bytes.append(byte)
    }

    mutating func serialize(_ span: RawSpan) throws(SerializationError) {
      // Every bit pattern is a `UInt8`, so any bytes may be read as them.
      let span = unsafe Span<UInt8>(_bytes: span)
      for index in span.indices {
        bytes.append(span[index])
      }
    }

    consuming func finish() throws(SerializationError) {
      slot.value = .byteString(bytes)
    }
  }

  struct ArraySerializer: CommonArraySerializer, ~Copyable, ~Escapable {
    var slot: MutableRef<CBOR>
    var elements: [CBOR] = []
    /// The element being written, which joins `elements` when the next one starts.
    var current: CBOR?

    var structurePath: StructurePath { StructurePath([]) }

    @_lifetime(copy slot)
    init(
      slot: consuming MutableRef<CBOR>,
      elementCount: Int?
    ) {
      self.slot = slot
      elements.reserveCapacity(elementCount ?? 0)
    }

    mutating func flush() {
      if let current { elements.append(current) }
      current = nil
    }

    @_lifetime(&self)
    mutating func elementSerializer() throws(SerializationError) -> CBORValueSerializer {
      flush()
      current = .null
      return CBORValueSerializer(slot: MutableRef(&current!))
    }

    consuming func finish() throws(SerializationError) {
      flush()
      slot.value = .array(elements)
    }
  }

  /// The entries of a map, and the entry being written.
  struct Entries {
    var map: [CBOR: CBOR] = [:]
    var key = CBOR.null
    var value = CBOR.null
    var isWriting = false

    /// Starts an entry, after keeping the one before it.
    mutating func begin(key: CBOR = .null) throws(SerializationError) {
      try flush()
      self.key = key
      value = .null
      isWriting = true
    }

    mutating func flush() throws(SerializationError) {
      guard isWriting else { return }
      isWriting = false
      // Keys that differ in Swift can be one key in CBOR, as two NaNs are.
      guard map.updateValue(value, forKey: key) == nil else {
        throw .invalidValue("Two keys of a map are the same CBOR")
      }
    }
  }

  /// Writes a dictionary, whose keys are any CBOR.
  struct MapSerializer: CommonDictionarySerializer, ~Copyable, ~Escapable {
    var slot: MutableRef<CBOR>
    var entries = Entries()

    var structurePath: StructurePath { StructurePath([]) }

    @_lifetime(copy slot)
    init(
      slot: consuming MutableRef<CBOR>,
      pairCount: Int?
    ) {
      self.slot = slot
      entries.map.reserveCapacity(pairCount ?? 0)
    }

    @_lifetime(&self)
    mutating func keySerializer() throws(SerializationError) -> CBORValueSerializer {
      try entries.begin()
      return CBORValueSerializer(slot: MutableRef(&entries.key))
    }

    @_lifetime(&self)
    mutating func valueSerializer() throws(SerializationError) -> CBORValueSerializer {
      guard entries.isWriting else {
        throw .invalidValue("A value of a map was written before its key")
      }
      return CBORValueSerializer(slot: MutableRef(&entries.value))
    }

    @_lifetime(&self, copy key)
    mutating func valueSerializer(forKey key: UTF8Span) throws(SerializationError)
      -> CBORValueSerializer
    {
      try entries.begin(key: .textString(String(copying: key)))
      return CBORValueSerializer(slot: MutableRef(&entries.value))
    }

    consuming func finish() throws(SerializationError) {
      try entries.flush()
      slot.value = .map(entries.map)
    }
  }

  /// Writes the fields of a struct, or the associated values of an enum's case.
  struct StructSerializer: CommonStructSerializer, ~Copyable, ~Escapable {
    var slot: MutableRef<CBOR>
    var entries = Entries()
    /// The name of the case, when this writes an enum.
    let enumCase: String?

    var structurePath: StructurePath { StructurePath([]) }

    @_lifetime(copy slot)
    init(
      slot: consuming MutableRef<CBOR>,
      fieldCount: Int?,
      enumCase: String?
    ) {
      self.slot = slot
      self.enumCase = enumCase
      entries.map.reserveCapacity(fieldCount ?? 0)
    }

    @_lifetime(&self, copy key)
    mutating func valueSerializer(forKey key: UTF8Span) throws(SerializationError)
      -> CBORValueSerializer
    {
      try entries.begin(key: .textString(String(copying: key)))
      return CBORValueSerializer(slot: MutableRef(&entries.value))
    }

    consuming func finish() throws(SerializationError) {
      try entries.flush()
      if let enumCase {
        slot.value = .map([.textString(enumCase): .map(entries.map)])
      } else {
        slot.value = .map(entries.map)
      }
    }
  }
}
