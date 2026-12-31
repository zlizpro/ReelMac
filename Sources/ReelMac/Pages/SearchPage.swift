import AppKit
import Combine
import GuoDuoKit
import SwiftUI

// MARK: - 搜索

/// 搜索页输入条：局部状态保存输入，避免每敲一个字发布 AppState 触发整页重绘/失去焦点。
private struct SearchBar: View {
    let initialText: String
    let focusRequest: Int
    let onSubmit: (String) -> Void
    let onTextChange: (String) -> Void
    @State private var text = ""

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.rmMuted)
                RMPlainTextField(text: $text, placeholder: L10n.t("搜索剧名、演员或关键词…"),
                                 fontSize: 13, focusRequest: focusRequest) { value in onSubmit(value) }
                    .frame(maxWidth: .infinity)
                    .frame(height: 20)
            }
            .padding(.horizontal, 12).frame(height: 34)
            .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.rmBorder, lineWidth: 1))

            Button("搜索") { onSubmit(text) }
                .buttonStyle(RMPrimaryButtonStyle())
        }
        .onAppear { text = initialText }
        .onChange(of: initialText) { newValue in
            if newValue != text { text = newValue }
        }
        .onChange(of: text) { newValue in
            onTextChange(newValue)
        }
    }
}

public struct SearchPageView: View {
    @ObservedObject public var state: AppState
    public var focusRequest: Int = 0

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                pageHeader("搜索", subtitle: "三源合并：红果 · 西饭 · 河马")
                SearchBar(initialText: state.searchQuery, focusRequest: focusRequest,
                          onSubmit: { query in state.runSearch(query) },
                          onTextChange: { text in state.updateSearchSuggestions(for: text) })

                HStack(spacing: 8) {
                    Text("来源").font(.system(size: 11)).foregroundStyle(Color.rmMuted)
                    sourceChip("all", "全部")
                    sourceChip("xifan", "西饭")
                    sourceChip("hema", "河马")
                    Spacer(minLength: 0)
                }

                if let source = state.searchSourceFilter, !state.searchResults.isEmpty {
                    Text(source == "xifan" ? "西饭 · 都市热播" : "河马 · 免费短剧")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.rmSecondary)
                }

                if !state.searchSuggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(state.searchSuggestions, id: \.self) { word in
                            Button { state.runSearch(word) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 11)).foregroundStyle(Color.rmMuted)
                                    Text(word).font(.system(size: 12)).foregroundStyle(Color.rmText)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.rmBorder, lineWidth: 1))
                }

                if state.searchLoading && state.searchResults.isEmpty {
                    ProgressView("搜索中…").frame(maxWidth: .infinity).padding(.vertical, 40)
                } else if state.searchResults.isEmpty {
                    discoverySection
                } else {
                    if state.searchLoading {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("搜索中…").font(.system(size: 11)).foregroundStyle(Color.rmSecondary)
                        }
                    }
                    LazyVGrid(columns: RMVGRID.adaptive, alignment: .leading, spacing: 18) {
                        ForEach(Array(state.searchResults.enumerated()), id: \.element.id) { idx, s in
                            PosterCard(state: state, series: s)
                                .onAppear {
                                    if idx >= state.searchResults.count - 3
                                        && state.searchMore && !state.searchLoading && !state.searchLoadingMore {
                                        state.loadMoreSearch()
                                    }
                                }
                        }
                    }
                    if state.searchLoadingMore {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 6)
                    } else if state.searchMore {
                        Button("加载更多（已加载 \(state.searchResults.count) 部）") { state.loadMoreSearch() }
                            .buttonStyle(RMGhostButtonStyle())
                            .frame(maxWidth: .infinity).padding(.top, 6)
                            .onAppear {
                                if state.searchMore && !state.searchLoading && !state.searchLoadingMore {
                                    state.loadMoreSearch()
                                }
                            }
                    } else {
                        Text("已显示全部 \(state.searchResults.count) 部")
                            .font(.system(size: 11)).foregroundStyle(Color.rmMuted)
                            .frame(maxWidth: .infinity).padding(.top, 6)
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 34)
        }
        .background(Color.rmCanvas)
        .task { await state.loadHotKeywordsIfNeeded() }
    }

    @ViewBuilder
    private var discoverySection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if state.searchSourceFilter != nil {
                Text("该来源暂无可展示内容")
                    .font(.system(size: 12)).foregroundStyle(Color.rmSecondary).padding(.vertical, 30)
            } else {
                if !state.recentSearches.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("最近搜索").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.rmText)
                            Spacer()
                            Button("清空") { state.clearRecentSearches() }
                                .buttonStyle(.plain)
                                .font(.system(size: 11)).foregroundStyle(Color.rmSecondary)
                        }
                        FlowLayout(spacing: 8) {
                            ForEach(state.recentSearches, id: \.self) { word in
                                keywordChip(word) { state.runSearch(word) }
                            }
                        }
                    }
                }
                if !state.hotKeywords.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("热门搜索").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.rmText)
                        FlowLayout(spacing: 8) {
                            ForEach(state.hotKeywords.prefix(20), id: \.self) { word in
                                keywordChip(word) { state.runSearch(word) }
                            }
                        }
                    }
                }
                if state.recentSearches.isEmpty && state.hotKeywords.isEmpty {
                    Text("输入关键词开始搜索，或直接从首页选剧。")
                        .font(.system(size: 12)).foregroundStyle(Color.rmSecondary).padding(.vertical, 30)
                }
            }
        }
        .padding(.top, 2)
    }

    private func sourceChip(_ id: String, _ label: String) -> some View {
        let selected: Bool = id == "all" ? state.searchSourceFilter == nil : state.searchSourceFilter == id
        return Button {
            if id == "all" {
                if state.searchSourceFilter != nil { state.clearSourceBrowse() }
            } else {
                state.openSourceBrowse(id)
            }
        } label: {
            Text(label)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? .white : Color.rmSecondary)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(selected ? Color.rmAccent : Color.rmSurface2, in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : Color.rmBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func keywordChip(_ word: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(word)
                .font(.system(size: 11))
                .foregroundStyle(Color.rmText)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Color.rmSurface2, in: Capsule())
                .overlay(Capsule().stroke(Color.rmBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
