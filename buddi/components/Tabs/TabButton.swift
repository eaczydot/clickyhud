//
//  TabButton.swift
//  buddi
//
//

import SwiftUI

enum TabIcon {
    case system(String)
    case clicky
}

struct TabButton: View {
    let label: String
    let icon: TabIcon
    let selected: Bool
    let onClick: () -> Void
    
    var body: some View {
        Button(action: onClick) {
            Group {
                switch icon {
                case .system(let name):
                    Image(systemName: name)
                case .clicky:
                    ClickyGlyphView(size: 13, glow: selected)
                }
            }
            .padding(.horizontal, 15)
            .contentShape(Capsule())
        }
        .buttonStyle(PlainButtonStyle())
        .help(label)
    }
}

#Preview {
    TabButton(label: "Home", icon: .system("tray.fill"), selected: true) {
        print("Tapped")
    }
}
