#pragma once

#include <QHash>
#include <QKeySequence>
#include <QList>
#include <QObject>

// A command whose key the writer can change in Settings. The name is the
// English menu text and keys the saved setting; the section and title are
// what the Settings window shows, translated.
struct ShortcutCommand {
  QString section;
  QString name;
  QString title;
  QKeySequence defaultKeys;
};

// The keys of every menu command, shared by all windows and kept in the
// app's settings. Only keys that differ from the defaults are saved, so a
// later default change still reaches writers who never touched that key.
class Shortcuts : public QObject {
  Q_OBJECT

public:
  static Shortcuts &shared();
  static const QList<ShortcutCommand> &commands();
  static QKeySequence defaultKeys(const QString &command);

  QKeySequence keys(const QString &command) const;
  // The command that `keys` runs, or an empty name.
  QString commandFor(const QKeySequence &keys) const;
  // Rejects a key that types text or that macOS and the Settings item keep.
  // A key another command had moves here, as Qt runs neither command of a
  // key claimed twice.
  bool setKeys(const QString &command, const QKeySequence &keys);
  void restoreDefaults();

  // False for a key without Cmd, Option, or Control, which would take a
  // letter away from the text, and for keys reserved by macOS or Write.
  // The Return Key commands may also take Return with any modifiers.
  static bool isAssignable(const QString &command, const QKeySequence &keys);
  // The Return Key commands, which the editor runs rather than a menu.
  static bool isTypingCommand(const QString &command);

signals:
  void changed();

private:
  Shortcuts();
  void save(const QString &command);

  QHash<QString, QKeySequence> m_keys;
};
