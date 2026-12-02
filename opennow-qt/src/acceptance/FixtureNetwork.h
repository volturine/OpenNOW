#pragma once

#include <QByteArray>
#include <QList>
#include <QNetworkAccessManager>
#include <QUrl>

#include <functional>
#include <optional>

// A network that never leaves the process: each request is answered by a handler, and one the
// handler does not answer fails as a refused connection. Tests and acceptance runs give it to
// the classes that talk to Steam.
class FixtureNetwork final : public QNetworkAccessManager
{
    Q_OBJECT

public:
    struct Request {
        Operation operation = GetOperation;
        QUrl url;
        QByteArray body;
        int transferTimeout = 0;
    };
    struct Response {
        int status = 200;
        QByteArray body;
    };
    using Handler = std::function<std::optional<Response>(const Request &)>;

    explicit FixtureNetwork(Handler handler, QObject *parent = nullptr);

    // Every request asked for, in order.
    [[nodiscard]] const QList<Request> &requests() const { return m_requests; }
    void setHandler(Handler handler) { m_handler = std::move(handler); }

    // Steam's public endpoints as acceptance runs see them: a store search that knows "Acceptance
    // Quest", the layout query for it (a key "rejected" is refused), file details and downloads.
    static Handler steamFixtures();

protected:
    QNetworkReply *createRequest(Operation operation, const QNetworkRequest &request,
                                 QIODevice *outgoingData) override;

private:
    Handler m_handler;
    QList<Request> m_requests;
};
