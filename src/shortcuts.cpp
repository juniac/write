#include "shortcuts.h"

#include <QSettings>

namespace {

const QString settingsGroup = QStringLiteral("shortcuts/");

// Qt spells Cmd as Ctrl and the Control key as Meta.
QKeySequence portable(const char *keys) {
  return QKeySequence(QString::fromLatin1(keys), QKeySequence::PortableText);
}

// Cmd+, opens Settings, so it can never be taken away from there. Cmd+Q,
// Cmd+H, and Cmd+Option+H belong to the application menu macOS builds.
const QList<QKeySequence> &reservedKeys() {
  static const QList<QKeySequence> reserved{portable("Ctrl+,"), portable("Ctrl+Q"),
                                            portable("Ctrl+H"), portable("Ctrl+Alt+H")};
  return reserved;
}

}

Shortcuts &Shortcuts::shared() {
  static Shortcuts instance;
  return instance;
}

// The menus' order, which the Settings window lists them in. Built on first
// use, once the translator is installed.
const QList<ShortcutCommand> &Shortcuts::commands() {
  static const QList<ShortcutCommand> list{
    {tr("File"), QStringLiteral("New Window"), tr("New Window"), portable("Ctrl+N")},
    {tr("File"), QStringLiteral("Open…"), tr("Open…"), portable("Ctrl+O")},
    {tr("File"), QStringLiteral("Save"), tr("Save"), portable("Ctrl+S")},
    {tr("File"), QStringLiteral("Save As…"), tr("Save As…"), portable("Ctrl+Shift+S")},
    {tr("File"), QStringLiteral("Print…"), tr("Print…"), portable("Ctrl+P")},
    {tr("File"), QStringLiteral("Close Window"), tr("Close Window"), portable("Ctrl+W")},
    {tr("Edit"), QStringLiteral("Undo"), tr("Undo"), portable("Ctrl+Z")},
    {tr("Edit"), QStringLiteral("Redo"), tr("Redo"), portable("Ctrl+Shift+Z")},
    {tr("Edit"), QStringLiteral("Cut"), tr("Cut"), portable("Ctrl+X")},
    {tr("Edit"), QStringLiteral("Copy"), tr("Copy"), portable("Ctrl+C")},
    {tr("Edit"), QStringLiteral("Paste"), tr("Paste"), portable("Ctrl+V")},
    {tr("Edit"), QStringLiteral("Select All"), tr("Select All"), portable("Ctrl+A")},
    {tr("Edit"), QStringLiteral("Copy as HTML"), tr("Copy as HTML"), portable("Ctrl+Shift+C")},
    {tr("Edit"), QStringLiteral("Find"), tr("Find"), portable("Ctrl+F")},
    // Cmd+H belongs to macOS, which hides the app with it.
    {tr("Edit"), QStringLiteral("Find and Replace"), tr("Find and Replace"), portable("Ctrl+Alt+F")},
    {tr("Edit"), QStringLiteral("Bold"), tr("Bold"), portable("Ctrl+B")},
    {tr("Edit"), QStringLiteral("Italic"), tr("Italic"), portable("Ctrl+I")},
    {tr("Edit"), QStringLiteral("Strikethrough"), tr("Strikethrough"), portable("Ctrl+Shift+X")},
    {tr("Edit"), QStringLiteral("Link"), tr("Link"), portable("Ctrl+K")},
    {tr("View"), QStringLiteral("Bigger"), tr("Bigger"), portable("Ctrl+=")},
    {tr("View"), QStringLiteral("Smaller"), tr("Smaller"), portable("Ctrl+-")},
    {tr("View"), QStringLiteral("Actual Size"), tr("Actual Size"), portable("Ctrl+0")},
    {tr("View"), QStringLiteral("Enter Full Screen"), tr("Enter Full Screen"), portable("Ctrl+Meta+F")},
    {tr("Window"), QStringLiteral("Minimize"), tr("Minimize"), portable("Ctrl+M")},
    {tr("Window"), QStringLiteral("Zoom"), tr("Zoom"), QKeySequence()},
    // Typing keys for the editor rather than menu items.
    {tr("Return Key"), QStringLiteral("Line Break"), tr("Line Break"), portable("Return")},
    {tr("Return Key"), QStringLiteral("Paragraph Break"), tr("Paragraph Break"), portable("Ctrl+Return")},
    {tr("Return Key"), QStringLiteral("Horizontal Rule"), tr("Horizontal Rule"), portable("Shift+Return")},
  };
  return list;
}

QKeySequence Shortcuts::defaultKeys(const QString &command) {
  for (const ShortcutCommand &entry : commands()) {
    if (entry.name == command)
      return entry.defaultKeys;
  }
  return {};
}

// An empty saved value is a key the writer cleared, unlike a missing one.
Shortcuts::Shortcuts() {
  QSettings settings;
  for (const ShortcutCommand &entry : commands()) {
    const QVariant saved = settings.value(settingsGroup + entry.name);
    m_keys.insert(entry.name, saved.isValid()
                                ? QKeySequence(saved.toString(), QKeySequence::PortableText)
                                : entry.defaultKeys);
  }
}

bool Shortcuts::isTypingCommand(const QString &command) {
  return command == QStringLiteral("Line Break") || command == QStringLiteral("Paragraph Break")
         || command == QStringLiteral("Horizontal Rule");
}

QKeySequence Shortcuts::keys(const QString &command) const {
  return m_keys.value(command);
}

QString Shortcuts::commandFor(const QKeySequence &keys) const {
  if (keys.isEmpty())
    return {};
  for (auto it = m_keys.cbegin(); it != m_keys.cend(); ++it) {
    if (it.value() == keys)
      return it.key();
  }
  return {};
}

bool Shortcuts::isAssignable(const QString &command, const QKeySequence &keys) {
  if (keys.isEmpty())
    return true;
  if (keys.count() != 1 || reservedKeys().contains(keys))
    return false;
  const QKeyCombination combination = keys[0];
  const Qt::Key key = combination.key();
  // Return with any modifier breaks a line somehow, so only the Return Key
  // commands may take it bare or with Shift.
  if (isTypingCommand(command) && (key == Qt::Key_Return || key == Qt::Key_Enter))
    return true;
  if (key >= Qt::Key_F1 && key <= Qt::Key_F35)
    return true;
  return combination.keyboardModifiers()
         & (Qt::ControlModifier | Qt::AltModifier | Qt::MetaModifier);
}

bool Shortcuts::setKeys(const QString &command, const QKeySequence &keys) {
  if (!m_keys.contains(command) || !isAssignable(command, keys))
    return false;
  if (m_keys.value(command) == keys)
    return true;
  const QString previousOwner = commandFor(keys);
  if (!previousOwner.isEmpty()) {
    m_keys.insert(previousOwner, QKeySequence());
    save(previousOwner);
  }
  m_keys.insert(command, keys);
  save(command);
  emit changed();
  return true;
}

void Shortcuts::restoreDefaults() {
  QSettings().remove(QStringLiteral("shortcuts"));
  for (const ShortcutCommand &entry : commands())
    m_keys.insert(entry.name, entry.defaultKeys);
  emit changed();
}

void Shortcuts::save(const QString &command) {
  QSettings settings;
  const QKeySequence keys = m_keys.value(command);
  if (keys == defaultKeys(command))
    settings.remove(settingsGroup + command);
  else
    settings.setValue(settingsGroup + command, keys.toString(QKeySequence::PortableText));
}
