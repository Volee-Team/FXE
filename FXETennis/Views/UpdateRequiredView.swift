//
//  UpdateRequiredView.swift
//  FXETennis
//
//  The required-update gate (20261130000005): shown instead of the app when
//  this version is below app_settings.min_app_version (SessionStore
//  `updateRequired`). The minimum is raised only for a release players must
//  have, so nobody sees this after an ordinary release. One line and one
//  button to the App Store; nothing else, because nothing else here should
//  work on a version that has to go.
//

import SwiftUI

struct UpdateRequiredView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            CourtBackdrop(strength: .front)

            VStack(spacing: 0) {
                BrandHeader(height: 250) {
                    Wordmark()
                        .padding(.top, Brand.Spacing.xxl + Brand.Spacing.sm)
                }

                ScrollView {
                    VStack(spacing: Brand.Spacing.lg) {
                        Text("Please update \(Club.name) to keep using it.")
                            .brandFont(.body)
                            .foregroundStyle(Brand.textPrimary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("update.message")

                        Button {
                            openURL(AppVersion.storeURL)
                        } label: {
                            Text("Update")
                                .brandFont(.button)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: Brand.Layout.comfortableTapTarget)
                                .foregroundStyle(Brand.textOnNavy)
                                .background(Brand.navy, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("update.button")
                    }
                    .padding(Brand.Spacing.pageMargin)
                    .padding(.top, Brand.Spacing.lg)
                }
            }
            .ignoresSafeArea(edges: .top)
        }
    }
}
