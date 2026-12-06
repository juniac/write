import AppKit
import ObjectiveC

/// After every edit, NSTextStorage looks for glyph info attributes by
/// walking every attribute run in the whole text, not only the edited part.
/// Styled Markdown has a run for each marker and each emphasis, so in a long
/// document that walk is most of what a keystroke costs. Write never sets a
/// glyph info attribute, so its storage skips the pass.
enum TextStorageTuning {
  private static let selector = Selector(("fixGlyphInfoAttributeInRange:"))

  /// A subclass of the storage's own class, made once, whose glyph info
  /// pass does nothing. Nil when AppKit no longer has that pass to skip.
  private static let tunedClass: AnyClass? = {
    let base: AnyClass = type(of: NSTextStorage())
    guard let method = class_getInstanceMethod(base, selector),
      let subclass = objc_allocateClassPair(base, "WriteTextStorage", 0)
    else { return nil }
    let skip: @convention(block) (AnyObject, NSRange) -> Void = { _, _ in }
    class_addMethod(subclass, selector, imp_implementationWithBlock(skip), method_getTypeEncoding(method))
    objc_registerClassPair(subclass)
    return subclass
  }()

  static func skipGlyphInfoFixing(in storage: NSTextStorage) {
    guard let tunedClass, type(of: storage) == class_getSuperclass(tunedClass) else { return }
    object_setClass(storage, tunedClass)
  }
}
