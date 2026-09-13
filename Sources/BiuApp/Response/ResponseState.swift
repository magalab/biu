import BiuCore
import BiuCoreGRPC
import Foundation
import Observation

@MainActor
@Observable
final class ResponseState {
  var runID: UUID?
  var protocolName = "HTTP"
  var body = ""
  var prettyBody = ""
  var tree: [JSONTreeNode] = []
  var data: Data?
  var contentType = ""
  var headerRows: [ResponseHeaderRow] = []
  var cookieRows: [ResponseCookieRow] = []
  var isTruncated = false
  var previewURL: URL?
  var previewUsesFullResponseSpool = false
  var assertionEvaluations: [AssertionEvaluation] = []
  var graphqlErrors: [GraphQLError] = []
  var statusCode: Int?
  var duration = ""
  var byteCount = 0
  private(set) var streamingMessageCount = 0
  private(set) var hasReachedMessageCap = false
  var fullResponseURL: URL?
  var captureFullResponse = false
  var tab = ResponseTab.preview
  var bodyMode = ResponseBodyMode.raw
  var searchText = ""
  var isSearchPresented = false
  @ObservationIgnored private var streamingBodyData = Data()
  @ObservationIgnored private var streamingBodyText = ""
  private static let streamingBodyRenderBatchSize = 32

  func resetForNewRequest(protocolName: String = "HTTP") {
    runID = nil
    self.protocolName = protocolName
    body = ""
    prettyBody = ""
    tree = []
    data = nil
    contentType = ""
    headerRows = []
    cookieRows = []
    isTruncated = false
    assertionEvaluations = []
    graphqlErrors = []
    statusCode = nil
    duration = ""
    byteCount = 0
    streamingMessageCount = 0
    hasReachedMessageCap = false
    streamingBodyData.removeAll(keepingCapacity: false)
    streamingBodyText.removeAll(keepingCapacity: false)
    tab = .preview
    bodyMode = .raw
  }

  func resetForSend(protocolName: String = "HTTP") {
    resetForNewRequest(protocolName: protocolName)
  }

  func apply(_ output: RequestExecutionOutput) {
    runID = output.runID
    protocolName = output.protocolName
    statusCode = output.statusCode
    duration = output.duration
    byteCount = output.byteCount
    body = output.response
    prettyBody = output.prettyResponse
    tree = output.responseTree
    data = output.bodyData
    contentType = output.contentType
    headerRows = output.headerRows
    cookieRows = output.cookieRows
    isTruncated = output.isTruncated
    assertionEvaluations = output.assertionEvaluations
    graphqlErrors = output.graphqlErrors
    fullResponseURL = output.fullResponseURL
    bodyMode = output.prettyResponse.isEmpty ? .raw : .pretty
    clearStreamingAccumulator()
    tab = .preview
  }

  func appendGRPCStreamingMessage(_ message: GRPCStreamingMessage) {
    protocolName = "gRPC"
    guard streamingMessageCount < GRPCStreamingLimits.maximumResponseMessages else {
      isTruncated = true
      return
    }
    if streamingMessageCount > 0 {
      streamingBodyText.append("\n\n")
      streamingBodyData.append(contentsOf: Data("\n\n".utf8))
    }
    streamingBodyText.append(message.responseJSON)
    streamingBodyData.append(contentsOf: Data(message.responseJSON.utf8))
    contentType = "application/json"
    byteCount += message.responseBytes.count
    streamingMessageCount += 1
    if streamingMessageCount == GRPCStreamingLimits.maximumResponseMessages {
      hasReachedMessageCap = true
      flushStreamingBody()
      bodyMode = .raw
      return
    }
    let shouldFlush =
      streamingMessageCount < Self.streamingBodyRenderBatchSize
      || streamingMessageCount.isMultiple(of: Self.streamingBodyRenderBatchSize)
    if shouldFlush {
      flushStreamingBody()
    }
    bodyMode = .raw
  }

  func applyGRPCCancellation() -> String {
    flushStreamingBody()
    statusCode = nil
    let retainedMessageCount = streamingMessageCount
    clearStreamingAccumulator()
    guard retainedMessageCount > 0 else {
      body = String(localized: "gRPC request cancelled.")
      prettyBody = ""
      data = nil
      return String(localized: "Cancelled")
    }
    isTruncated = true
    body += "\n\n\(String(localized: "gRPC request cancelled."))"
    data = Data(body.utf8)
    prettyBody = ""
    let format = String(localized: "Cancelled · %lld message(s) retained")
    return String(format: format, Int64(retainedMessageCount))
  }

  func finalizeGRPCStreamingBody() {
    flushStreamingBody()
  }

  func clearAfterFailure(protocolName: String = "HTTP") {
    runID = nil
    self.protocolName = protocolName
    body = ""
    prettyBody = ""
    tree = []
    data = nil
    contentType = ""
    headerRows = []
    cookieRows = []
    isTruncated = false
    assertionEvaluations = []
    graphqlErrors = []
    statusCode = nil
    duration = ""
    byteCount = 0
    clearStreamingAccumulator()
    bodyMode = .raw
  }

  private func flushStreamingBody() {
    body = streamingBodyText
    data = streamingBodyData
    prettyBody = ""
  }

  private func clearStreamingAccumulator() {
    streamingMessageCount = 0
    hasReachedMessageCap = false
    streamingBodyData.removeAll(keepingCapacity: false)
    streamingBodyText.removeAll(keepingCapacity: false)
  }
}
