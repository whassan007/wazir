import AppKit
import FleetCore
import SwiftUI

struct ReleaseNotesView: View {
    @State private var selectedTag: String = "ALL"
    @State private var selectedCategory: FleetReleaseCategory? = nil
    @State private var searchText: String = ""
    @State private var statusBanner: String? = nil

    private var filteredReleases: [FleetReleaseVersion] {
        FleetReleaseNotesCatalog.releases.compactMap { rel in
            if selectedTag != "ALL" && rel.tag != selectedTag { return nil }
            let filteredHighlights = rel.highlights.filter { h in
                if let cat = selectedCategory, h.category != cat { return false }
                if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let q = searchText
                    return rel.headline.localizedCaseInsensitiveContains(q)
                        || rel.overview.localizedCaseInsensitiveContains(q)
                        || h.title.localizedCaseInsensitiveContains(q)
                        || h.summary.localizedCaseInsensitiveContains(q)
                }
                return true
            }
            if filteredHighlights.isEmpty && (selectedCategory != nil || !searchText.isEmpty) { return nil }
            var copy = rel
            copy.highlights = filteredHighlights
            return copy
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            heroHeader
            Divider()
            if let statusBanner {
                Banner(kind: .info, text: statusBanner)
                Divider()
            }
            filterBar
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(filteredReleases) { release in
                        releaseCard(release)
                    }
                }
                .padding(20)
            }
        }
        .navigationTitle("What's New in Fleet")
    }

    private var heroHeader: some View {
        HStack(spacing: 14) {
            Image(systemName: "sparkles.rectangle.stack.fill")
                .font(.title)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Fleet Release Notes")
                        .font(.title2.weight(.semibold))
                    Chip(text: "\(FleetReleaseNotesCatalog.currentVersionTag) · Build \(FleetReleaseNotesCatalog.currentBuild)", color: .green)
                    Chip(text: "Public-Ready", color: .blue)
                }
                Text("High-level version history safe for public sharing, release announcements, and changelogs.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                if let latest = FleetReleaseNotesCatalog.releases.first {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(latest.toShareableAnnouncement(), forType: .string)
                    statusBanner = "Copied \(latest.tag) public announcement to clipboard."
                }
            } label: {
                Label("Copy Latest Announcement", systemImage: "megaphone")
            }
            .buttonStyle(.bordered)

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(FleetReleaseNotesCatalog.fullPublicMarkdown(), forType: .string)
                statusBanner = "Copied full public Markdown changelog to clipboard."
            } label: {
                Label("Copy Public Changelog", systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.bar)
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            Picker("Version", selection: $selectedTag) {
                Text("All Versions").tag("ALL")
                ForEach(FleetReleaseNotesCatalog.releases) { rel in
                    Text("\(rel.tag) (\(rel.date))").tag(rel.tag)
                }
            }
            .frame(width: 210)

            Picker("Category", selection: $selectedCategory) {
                Text("All Categories").tag(FleetReleaseCategory?.none)
                ForEach(FleetReleaseCategory.allCases) { cat in
                    Text(cat.rawValue).tag(FleetReleaseCategory?.some(cat))
                }
            }
            .frame(width: 210)

            TextField("Filter release notes…", text: $searchText)
                .textFieldStyle(.roundedBorder)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func releaseCard(_ release: FleetReleaseVersion) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(release.tag)
                    .font(.title3.monospaced().weight(.bold))
                Text(release.headline)
                    .font(.headline)
                if release.isLatest {
                    Chip(text: "Latest", color: .green)
                }
                Spacer()
                Text("Build \(release.build) · \(release.date)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(release.toPublicMarkdown(), forType: .string)
                    statusBanner = "Copied \(release.tag) Markdown release notes."
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("Copy \(release.tag) Markdown")
            }

            Text(release.overview)
                .font(.callout)
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 10)], spacing: 10) {
                ForEach(release.highlights) { h in
                    VStack(alignment: .leading, spacing: 4) {
                        Label(h.category.rawValue, systemImage: h.category.symbol)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(h.title)
                            .font(.callout.weight(.semibold))
                        Text(h.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background.tertiary, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }
}
