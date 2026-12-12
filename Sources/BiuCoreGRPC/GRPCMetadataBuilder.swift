import BiuCore
import Foundation
import GRPCCore

enum GRPCMetadataBuilder {
  static func makeMetadata(_ fields: [GRPCMetadataField]) throws -> Metadata {
    var metadata = Metadata()
    for field in fields where field.enabled {
      do {
        try GRPCRequestConfiguration.validateMetadataName(field.name, isBinary: field.isBinary)
      } catch {
        throw GRPCClientError.invalidMetadata(error.localizedDescription)
      }
      if field.isBinary {
        guard let data = Data(base64Encoded: field.value) else {
          throw GRPCClientError.invalidMetadata(
            "binary value for '\(field.name)' must be base64")
        }
        metadata.addBinary(Array(data), forKey: field.name)
      } else {
        guard HTTPHeaderValidation.isValidValue(field.value) else {
          throw GRPCClientError.invalidMetadata("values cannot contain control characters")
        }
        metadata.addString(field.value, forKey: field.name)
      }
    }
    return metadata
  }
}
