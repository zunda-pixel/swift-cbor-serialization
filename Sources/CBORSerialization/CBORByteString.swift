public import Serialization

/// Writes and reads `[UInt8]` as a CBOR byte string.
///
/// Without it `[UInt8]` is an array of integers, as any other array is:
///
/// ```swift
/// @CommonSerializable
/// @CommonDeserializable
/// struct Assertion {
///   @SerializeBy(CBORByteString()) let signature: [UInt8]
///   @SerializeBy(CBORByteString()) let authenticatorData: [UInt8]
/// }
/// ```
public struct CBORByteString: CommonSerializationStrategy, CommonDeserializationStrategy, Sendable {
  public init() {}

  public func serialize(
    _ value: borrowing [UInt8],
    to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
  ) throws(SerializationError) {
    try serializer.serializeBytes(value.span.bytes)
  }

  public func deserialize(
    from deserializer: consuming some (CommonDeserializer & ~Copyable & ~Escapable)
  ) throws(DeserializationError) -> [UInt8] {
    try deserializer.deserializeBytes(Visitor())
  }

  struct Visitor: DeserializationBytesVisitor {
    typealias DeserializedValue = [UInt8]

    func visitBytes(_ span: RawSpan) throws(DeserializationError) -> [UInt8] {
      // Every bit pattern is a `UInt8`, so any bytes may be read as them.
      let bytes = unsafe Span<UInt8>(_bytes: span)
      return Array(capacity: bytes.count) { output in
        for index in bytes.indices {
          output.append(bytes[index])
        }
      }
    }
  }
}
