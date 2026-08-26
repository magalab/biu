import SwiftUI

struct ResponseHeadersTableView: View {
  let rows: [ResponseHeaderRow]
  let surface: Color
  let surfaceRaised: Color

  var body: some View {
    if rows.isEmpty {
      emptyState
    } else {
      GeometryReader { proxy in
        ScrollView([.horizontal, .vertical]) {
          LazyVStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
              Text("Name").frame(width: 190, alignment: .topLeading)
              Text("Value").frame(width: 520, alignment: .topLeading)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(surfaceRaised)
            ForEach(rows) { row in
              HStack(alignment: .top, spacing: 0) {
                Text(row.name)
                  .fixedSize(horizontal: false, vertical: true)
                  .frame(width: 190, alignment: .topLeading)
                Text(row.value)
                  .fixedSize(horizontal: false, vertical: true)
                  .frame(width: 520, alignment: .topLeading)
                  .textSelection(.enabled)
              }
              .font(.system(.body, design: .monospaced))
              .padding(.horizontal, 16)
              .padding(.vertical, 10)
              .background(surface)
              .overlay(alignment: .bottom) { Color.secondary.opacity(0.12).frame(height: 1) }
            }
          }
          .frame(minWidth: 726, minHeight: proxy.size.height, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private var emptyState: some View {
    VStack(spacing: 10) {
      Image(systemName: "list.bullet.rectangle")
        .font(.title2)
        .foregroundStyle(.secondary)
      Text("No response headers")
        .font(.headline)
      Text("Response headers will appear here")
        .font(.callout)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

struct ResponseCookiesTableView: View {
  let rows: [ResponseCookieRow]
  let surface: Color
  let surfaceRaised: Color

  var body: some View {
    if rows.isEmpty {
      VStack(spacing: 10) {
        Image(systemName: "circle.grid.2x2")
          .font(.title2)
          .foregroundStyle(.secondary)
        Text("No response cookies")
          .font(.headline)
        Text("Cookies set by the response will appear here")
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      GeometryReader { proxy in
        ScrollView([.horizontal, .vertical]) {
          LazyVStack(spacing: 0) {
            cookieHeader
            ForEach(rows) { row in cookieRow(row) }
          }
          .frame(minWidth: 1_060, minHeight: proxy.size.height, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private var cookieHeader: some View {
    HStack(alignment: .top, spacing: 0) {
      Text("Name").frame(width: 140, alignment: .topLeading)
      Text("Value").frame(width: 260, alignment: .topLeading)
      Text("Domain").frame(width: 180, alignment: .topLeading)
      Text("Path").frame(width: 110, alignment: .topLeading)
      Text("Expires").frame(width: 180, alignment: .topLeading)
      Text("Secure").frame(width: 80, alignment: .center)
      Text("HTTP only").frame(width: 100, alignment: .center)
    }
    .font(.caption.weight(.semibold))
    .foregroundStyle(.secondary)
    .padding(.horizontal, 16)
    .padding(.vertical, 9)
    .background(surfaceRaised)
  }

  private func cookieRow(_ row: ResponseCookieRow) -> some View {
    HStack(alignment: .top, spacing: 0) {
      Text(row.name).frame(width: 140, alignment: .topLeading)
      Text(row.value).frame(width: 260, alignment: .topLeading)
      Text(row.domain).frame(width: 180, alignment: .topLeading)
      Text(row.path).frame(width: 110, alignment: .topLeading)
      Group {
        if let expires = row.expires {
          Text(expires, format: .dateTime.year().month().day().hour().minute())
        } else {
          Text("Session")
        }
      }
      .frame(width: 180, alignment: .topLeading)
      cookieFlag(row.isSecure).frame(width: 80)
      cookieFlag(row.isHTTPOnly).frame(width: 100)
    }
    .font(.system(.body, design: .monospaced))
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .background(surface)
    .overlay(alignment: .bottom) { Color.secondary.opacity(0.12).frame(height: 1) }
  }

  private func cookieFlag(_ value: Bool) -> some View {
    Image(systemName: value ? "checkmark.circle.fill" : "minus")
      .foregroundStyle(value ? .green : .secondary)
  }
}
