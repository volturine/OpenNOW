#pragma once

#include <QDateTime>
#include <QHash>
#include <QObject>
#include <QStringList>
#include <QUrl>
#include <QVariantList>

#include <optional>

#include "input/SteamInputConfig.h"

class QNetworkAccessManager;

// Layouts imported from Steam: the files exactly as Steam published them, with a small index.
// Community layouts are fetched by their Steam Workshop ID through Steam's public file-details
// service, which needs no account or key.
class SteamLayoutLibrary final : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList layouts READ layouts NOTIFY layoutsChanged)
    Q_PROPERTY(bool importing READ importing NOTIFY importingChanged)
    Q_PROPERTY(QString message READ message NOTIFY messageChanged)

public:
    static constexpr qint64 maximumFileBytes = 2'000'000;
    // Re-bound inputs kept per layout; an index holding more than this was not written here.
    static constexpr int maximumOverrides = 512;

    // `directory` and `network` are for tests; by default layouts live in the app's data folder.
    explicit SteamLayoutLibrary(QObject *parent = nullptr, QString directory = {},
                                QNetworkAccessManager *network = nullptr);

    [[nodiscard]] QVariantList layouts() const;
    [[nodiscard]] bool importing() const { return m_importing; }
    [[nodiscard]] QString message() const { return m_message; }
    // The layout as it runs: the published file with the player's re-bindings applied.
    [[nodiscard]] std::optional<SteamInput::Config> config(const QString &id) const;

    // The Workshop ID in a pasted link or number. `steam://controllerconfig/<app>/<id>` and
    // Workshop page links both end in it.
    Q_INVOKABLE static QString workshopId(const QString &text);
    // Saves a layout file and returns its ID, or nothing if it is not a layout. Importing the same
    // Workshop layout again replaces the earlier copy.
    Q_INVOKABLE QString importText(const QString &vdf, const QString &workshopId = {},
                                   const QString &fallbackTitle = {});
    Q_INVOKABLE void importFile(const QUrl &file);
    // Downloads the layout a Steam link or Workshop ID points at and saves it.
    Q_INVOKABLE void importFromSteam(const QString &reference);
    Q_INVOKABLE void remove(const QString &id);
    // Re-binds one input of a layout in one action set to an action token such as "key:81"; an
    // empty token puts the published binding back. `source` is a layout source token.
    Q_INVOKABLE void setOverride(const QString &layoutId, int set, const QString &source,
                                 const QString &input, const QString &token);
    // What every control of a layout does as published, for the screen that re-binds them: one
    // entry per action set (base sets first, then layers) and source, each with its inputs, their
    // activators and bindings, and the player's replacement token, if any. Words are left to the
    // caller; bindings carry their short text.
    Q_INVOKABLE QVariantList controls(const QString &layoutId) const;

signals:
    void layoutsChanged();
    void importingChanged();
    void messageChanged();
    void layoutImported(const QString &id);
    // A re-binding changed what a layout does; the list of layouts is the same.
    void overridesChanged(const QString &id);

private:
    struct Entry {
        QString id;
        QString title;
        QString controllerType;
        QString workshopId;
        QDateTime importedAt;
        QStringList notes;
        // Inputs the player re-bound, by SteamInput::Config::overrideKey, as action tokens.
        QHash<QString, QString> overrides;
    };

    [[nodiscard]] const Entry *entry(const QString &id) const;
    // The layout exactly as published.
    [[nodiscard]] std::optional<SteamInput::Config> published(const QString &id) const;
    [[nodiscard]] QString filePath(const QString &id) const;
    void saveIndex() const;
    void setMessage(const QString &message);
    void setImporting(bool importing);
    void finishDownload(const QString &id, const QString &title, const QUrl &file);

    QString m_directory;
    QNetworkAccessManager *m_network = nullptr;
    QList<Entry> m_entries;
    mutable QHash<QString, SteamInput::Config> m_published;
    bool m_importing = false;
    QString m_message;
};
