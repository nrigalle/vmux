import SwiftUI

/// Bindings to the fields of one block value; every write sends the whole block back.
///
/// Main-actor isolated like the views that make it, so its bindings' closures may capture it.
@MainActor
struct InspectorBinding<Block> {
    let block: Block
    let update: (Block) -> Void

    /// A binding to one field.
    func callAsFunction<Value>(_ keyPath: any WritableKeyPath<Block, Value> & Sendable) -> Binding<Value> {
        Binding {
            block[keyPath: keyPath]
        } set: { value in
            var copy = block
            copy[keyPath: keyPath] = value
            update(copy)
        }
    }
}
