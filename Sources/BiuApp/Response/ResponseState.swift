import BiuCore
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
  var statusCode: Int?
  var duration = ""
  var byteCount = 0
  var fullResponseURL: URL?
  var captureFullResponse = false
  var tab = ResponseTab.preview
  var bodyMode = ResponseBodyMode.raw
  var searchText = ""
  var isSearchPresented = false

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
    statusCode = nil
    duration = ""
    byteCount = 0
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
    fullResponseURL = output.fullResponseURL
    bodyMode = output.prettyResponse.isEmpty ? .raw : .pretty
    tab = .preview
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
    statusCode = nil
    duration = ""
    byteCount = 0
    bodyMode = .raw
  }
}
