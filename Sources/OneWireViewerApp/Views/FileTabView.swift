import SwiftUI

struct FileTabView: View {
    @ObservedObject var vm: OneWireViewModel

    var body: some View {
        Text("1-Wire File System (loading in Task 5)")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
