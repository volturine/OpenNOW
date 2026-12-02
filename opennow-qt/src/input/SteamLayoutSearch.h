#pragma once

#include <QJsonObject>
#include <QList>
#include <QObject>
#include <QPointer>
#include <QStringList>
#include <QVariantList>

class QNetworkAccessManager;
class QNetworkReply;

// Finds community controller layouts for a game through Steam's file query service. Unlike
// fetching one layout by its ID, searching needs a Steam Web API key, which every Steam account
// can create for free; the key is sent only to Steam. A failure is a code for the caller to word.
class SteamLayoutSearch final : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool searching READ searching NOTIFY searchingChanged)
    // A search has finished since the last `clear()`, so an empty list is an answer.
    Q_PROPERTY(bool searched READ searched NOTIFY searchingChanged)
    Q_PROPERTY(QVariantList results READ results NOTIFY resultsChanged)
    // "" while all is well, "key-rejected" or "network" (with `failureDetail`) after a failed search.
    Q_PROPERTY(QString failure READ failure NOTIFY failureChanged)
    Q_PROPERTY(QString failureDetail READ failureDetail NOTIFY failureChanged)

public:
    struct Result {
        // The Steam Workshop ID, which is what a layout is imported by.
        QString id;
        QString title;
        QString summary;
        // Steam's name for the pad it was made on, such as `controller_triton`.
        QString controllerType;
        // What it uses, from Steam's own tags: gyro, touch menus and so on.
        QStringList features;
        // Made of the game's native Steam Input actions rather than keys and buttons.
        bool usesNativeActions = false;
        int subscriptions = 0;

        bool operator==(const Result &) const = default;
    };

    // Steam's app for controller layouts, and its file type for them in queries.
    static constexpr int layoutsApp = 241100;
    static constexpr int controllerBindings = 15;
    static constexpr int pageSize = 40;
    static constexpr int requestTimeoutMs = 20'000;
    // Steam games a name is looked up as, besides the name itself.
    static constexpr int appsPerName = 2;

    // `network` is for tests and acceptance runs; by default the search makes its own.
    explicit SteamLayoutSearch(QObject *parent = nullptr, QNetworkAccessManager *network = nullptr);

    [[nodiscard]] bool searching() const { return m_searching; }
    [[nodiscard]] bool searched() const { return m_searched; }
    [[nodiscard]] QVariantList results() const;
    [[nodiscard]] QList<Result> resultList() const { return m_results; }
    [[nodiscard]] QString failure() const { return m_failure; }
    [[nodiscard]] QString failureDetail() const { return m_failureDetail; }

    // The request for one game. Steam files a layout under the game's app ID, or under the
    // lower-case name of the shortcut for a game that is not on Steam.
    static QJsonObject query(const QString &app, const QString &text, const QString &controllerType);
    // Reads a query response. Steam sends numbers as text here, so both are accepted.
    static QList<Result> parseResults(const QByteArray &response);
    // Steam's app IDs in a store search response, best match first.
    static QStringList parseApps(const QByteArray &response);
    // A feature tag without its `feature_` prefix as words: Steam's tags run words together,
    // and misspell one.
    static QString featureName(const QString &tag);

    // Layouts for a game by name: those filed under the name itself, for games that are not on
    // Steam, then those filed under the Steam games the name matches, without repeats. Nothing
    // is asked without a game and a key, or while a search runs.
    Q_INVOKABLE void search(const QString &game, const QString &text = {}, const QString &controllerType = {},
                            const QString &key = {});
    // Forgets the last answer and stops a search in progress, so a newly shown search starts
    // empty rather than showing layouts found for another game.
    Q_INVOKABLE void clear();

signals:
    void searchingChanged();
    void resultsChanged();
    void failureChanged();

private:
    void lookUpApps(const QString &name);
    void queryNext();
    void finish(QString failure = {}, QString detail = {});

    QNetworkAccessManager *m_network = nullptr;
    // The request in flight, and which search it belongs to: a reply to a cleared one is ignored.
    QPointer<QNetworkReply> m_reply;
    quint64 m_generation = 0;
    bool m_searching = false;
    bool m_searched = false;
    QList<Result> m_results;
    QString m_failure;
    QString m_failureDetail;
    // The search in progress.
    QStringList m_candidates;
    QList<Result> m_found;
    QString m_text;
    QString m_controllerType;
    QString m_key;
};
