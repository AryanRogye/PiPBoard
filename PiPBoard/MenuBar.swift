//
//  ContentView.swift
//  PiPBoard
//
//  Created by Aryan Rogye on 12/18/25.
//

import SwiftUI
import PiPTiler

struct MenuBar: View {
    var body: some View {
        VStack {
            Button(action: {
                PiPTiler.move()
            }) {
                Text("Move PiP")
                    .foregroundStyle(.white)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color(.systemPink))
                    }
            }
            .padding(.horizontal)
            .buttonStyle(.plain)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding()
        .frame(width: 300, height: 400)
    }
}

#Preview {
    MenuBar()
}
