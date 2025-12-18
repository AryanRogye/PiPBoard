//
//  PiPBoardApp.swift
//  PiPBoard
//
//  Created by Aryan Rogye on 12/18/25.
//

import SwiftUI
import ApplicationServices
import AppKit

@main
struct PiPBoardApp: App { 
    
    @StateObject private var permissionService = PermissionService()
    
    var body: some Scene {
        MenuBarExtra {
            ZStack {
                if permissionService.isAccessibilityEnabled {
                    MenuBar()
                } else {
                    VStack(spacing: 8) {
                        Text("Accessibility permission is required for PiPBoard to control windows.")
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)

                        Button("Grant Accessibility Permission") {
                            permissionService.requestPermission()
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Open System Settings") {
                            permissionService.openPermissionSettings()
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding()
                }
            }
        } label: {
            Image(systemName: "window.ceiling.closed")
        }
        .menuBarExtraStyle(.window)
    }
}
