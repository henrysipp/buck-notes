/// Where a feature's generated `plugHandlers` registers its handlers. The app's router conforms.
public protocol IntentPlugging {
    /// `make` runs the first time `intent` is sent.
    func plug<I, H: IntentHandler<I>>(_ intent: I.Type, _ make: @escaping () -> H)
}
