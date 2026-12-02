#include "acceptance/FixtureNetwork.h"

#include <QIODevice>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QUrlQuery>

#include <algorithm>
#include <cstring>

namespace {
// A reply that hands over its response on the next turn of the event loop, as a real one would.
class FixtureReply final : public QNetworkReply
{
public:
    FixtureReply(QObject *parent, QNetworkAccessManager::Operation operation, const QNetworkRequest &request,
                 std::optional<FixtureNetwork::Response> response)
        : QNetworkReply(parent)
    {
        setRequest(request);
        setUrl(request.url());
        setOperation(operation);
        open(QIODevice::ReadOnly);
        QMetaObject::invokeMethod(this, [this, response = std::move(response)] { deliver(response); }, Qt::QueuedConnection);
    }

    void abort() override
    {
        if (isFinished()) return;
        m_body.clear();
        m_offset = 0;
        fail(OperationCanceledError, QStringLiteral("Operation canceled"));
    }
    bool isSequential() const override { return true; }
    qint64 bytesAvailable() const override { return m_body.size() - m_offset + QIODevice::bytesAvailable(); }

protected:
    qint64 readData(char *data, qint64 maximum) override
    {
        const auto count = std::min<qint64>(maximum, m_body.size() - m_offset);
        if (count <= 0) return isFinished() ? -1 : 0;
        std::memcpy(data, m_body.constData() + m_offset, static_cast<size_t>(count));
        m_offset += count;
        return count;
    }

private:
    void fail(NetworkError code, const QString &message)
    {
        setError(code, message);
        emit errorOccurred(code);
        setFinished(true);
        emit finished();
    }

    void deliver(const std::optional<FixtureNetwork::Response> &response)
    {
        if (isFinished()) return;
        if (!response) {
            fail(ConnectionRefusedError, QStringLiteral("The fixture network serves nothing at %1").arg(url().host()));
            return;
        }
        setAttribute(QNetworkRequest::HttpStatusCodeAttribute, response->status);
        m_body = response->body;
        emit metaDataChanged();
        emit downloadProgress(m_body.size(), m_body.size());
        // A listener may have aborted on seeing the size.
        if (isFinished()) return;
        emit readyRead();
        if (response->status >= 400) {
            const auto code = response->status == 401 ? AuthenticationRequiredError
                : response->status == 403 ? ContentAccessDenied
                : response->status == 404 ? ContentNotFoundError
                : response->status >= 500 ? InternalServerError : UnknownContentError;
            // Worded as Qt words it, with the whole URL.
            fail(code, QStringLiteral("Error transferring %1 - server replied: %2").arg(url().toString()).arg(response->status));
            return;
        }
        setFinished(true);
        emit finished();
    }

    QByteArray m_body;
    qint64 m_offset = 0;
};

struct Layout {
    const char *id;
    const char *app;
    const char *title;
    const char *summary;
    QStringList tags;
    int subscriptions;
};

QList<Layout> acceptanceLayouts()
{
    return {
        {"3100000001", "acceptance quest", "Shortcut Layout", "Filed under the game's name.",
         {QStringLiteral("controller_triton"), QStringLiteral("feature_gyro")}, 12},
        {"3100000002", "1245620", "Healer Layout",
         "Heals on the right trackpad, targets on the left, and every spell on a radial menu.",
         {QStringLiteral("controller_triton"), QStringLiteral("feature_touchmenu"), QStringLiteral("feature_keboard")}, 1200},
        {"3100000003", "1245620", "Official Actions", "",
         {QStringLiteral("controller_native"), QStringLiteral("controller_neptune")}, 88},
        // Filed under the name and an app both: one row.
        {"3100000001", "1245620", "Shortcut Layout", "", {QStringLiteral("controller_triton")}, 12},
        {"3100000004", "1245621", "Deck Layout", "", {QStringLiteral("controller_neptune"), QStringLiteral("feature_radialmenu")}, 5},
    };
}

QByteArray json(const QJsonObject &object) { return QJsonDocument(object).toJson(QJsonDocument::Compact); }

std::optional<FixtureNetwork::Response> queryFiles(const QUrlQuery &query)
{
    if (query.queryItemValue(QStringLiteral("key"), QUrl::FullyDecoded) == QStringLiteral("rejected"))
        return FixtureNetwork::Response{403, QByteArrayLiteral("<html>Forbidden</html>")};
    const auto input = QJsonDocument::fromJson(query.queryItemValue(QStringLiteral("input_json"), QUrl::FullyDecoded).toUtf8()).object();
    QString app;
    for (const auto &tag : input.value(QStringLiteral("required_kv_tags")).toArray()) {
        if (tag.toObject().value(QStringLiteral("key")).toString() == QStringLiteral("app"))
            app = tag.toObject().value(QStringLiteral("value")).toString();
    }
    const auto required = input.value(QStringLiteral("requiredtags")).toArray().first().toString();
    const auto words = input.value(QStringLiteral("search_text")).toString();
    QJsonArray files;
    for (const auto &layout : acceptanceLayouts()) {
        if (QString::fromLatin1(layout.app) != app) continue;
        if (!required.isEmpty() && !layout.tags.contains(required)) continue;
        if (!words.isEmpty() && !QString::fromLatin1(layout.title).contains(words, Qt::CaseInsensitive)) continue;
        QJsonArray tags;
        for (const auto &tag : layout.tags) tags.append(QJsonObject{{QStringLiteral("tag"), tag}});
        // Steam's mix of numbers and numbers as text.
        files.append(QJsonObject{
            {QStringLiteral("result"), files.size() % 2 == 0 ? QJsonValue(QStringLiteral("1")) : QJsonValue(1)},
            {QStringLiteral("publishedfileid"), QString::fromLatin1(layout.id)},
            {QStringLiteral("title"), QString::fromLatin1(layout.title)},
            {QStringLiteral("short_description"), QString::fromLatin1(layout.summary)},
            {QStringLiteral("lifetime_subscriptions"), QString::number(layout.subscriptions)},
            {QStringLiteral("tags"), tags},
        });
    }
    return FixtureNetwork::Response{200, json({{QStringLiteral("response"), QJsonObject{
        {QStringLiteral("total"), files.size()}, {QStringLiteral("publishedfiledetails"), files}}}})};
}

std::optional<FixtureNetwork::Response> fileDetails(const QByteArray &body)
{
    const auto id = QUrlQuery(QString::fromUtf8(body)).queryItemValue(QStringLiteral("publishedfileids[0]"));
    const auto layouts = acceptanceLayouts();
    const auto layout = std::find_if(layouts.cbegin(), layouts.cend(), [&](const Layout &layout) { return QString::fromLatin1(layout.id) == id; });
    QJsonObject details{{QStringLiteral("result"), 9}, {QStringLiteral("publishedfileid"), id}};
    if (layout != layouts.cend()) {
        details = {
            {QStringLiteral("result"), 1},
            {QStringLiteral("publishedfileid"), id},
            {QStringLiteral("consumer_app_id"), 241100},
            {QStringLiteral("title"), QString::fromLatin1(layout->title)},
            {QStringLiteral("file_url"), QStringLiteral("https://fixture.steamusercontent.com/ugc/%1").arg(id)},
        };
    }
    return FixtureNetwork::Response{200, json({{QStringLiteral("response"), QJsonObject{
        {QStringLiteral("result"), 1}, {QStringLiteral("resultcount"), 1},
        {QStringLiteral("publishedfiledetails"), QJsonArray{details}}}}})};
}

std::optional<FixtureNetwork::Response> layoutFile(const QString &path)
{
    const auto layouts = acceptanceLayouts();
    const auto layout = std::find_if(layouts.cbegin(), layouts.cend(), [&](const Layout &layout) {
        return path == QStringLiteral("/ugc/%1").arg(QString::fromLatin1(layout.id));
    });
    if (layout == layouts.cend()) return FixtureNetwork::Response{404, {}};
    const auto controller = layout->tags.contains(QStringLiteral("controller_neptune"))
        ? QStringLiteral("controller_neptune") : QStringLiteral("controller_triton");
    return FixtureNetwork::Response{200, QStringLiteral(
        "\"controller_mappings\" { \"title\" \"%1\" \"controller_type\" \"%2\""
        " \"group\" { \"id\" \"0\" \"mode\" \"four_buttons\" \"inputs\" {"
        " \"button_a\" { \"activators\" { \"Full_Press\" { \"bindings\" { \"binding\" \"key_press SPACE\" } } } } } }"
        " \"preset\" { \"id\" \"0\" \"name\" \"Default\" \"group_source_bindings\" { \"0\" \"button_diamond active\" } } }")
        .arg(QString::fromLatin1(layout->title), controller).toUtf8()};
}
}

FixtureNetwork::FixtureNetwork(Handler handler, QObject *parent)
    : QNetworkAccessManager(parent), m_handler(std::move(handler))
{
}

QNetworkReply *FixtureNetwork::createRequest(Operation operation, const QNetworkRequest &request, QIODevice *outgoingData)
{
    Request asked{operation, request.url(), outgoingData ? outgoingData->readAll() : QByteArray(), request.transferTimeout()};
    m_requests.append(asked);
    return new FixtureReply(this, operation, request, m_handler ? m_handler(asked) : std::nullopt);
}

FixtureNetwork::Handler FixtureNetwork::steamFixtures()
{
    return [](const Request &request) -> std::optional<Response> {
        const auto &url = request.url;
        if (url.scheme() != QStringLiteral("https")) return std::nullopt;
        const QUrlQuery query(url);
        if (url.host() == QStringLiteral("store.steampowered.com") && url.path() == QStringLiteral("/api/storesearch/")) {
            const auto term = query.queryItemValue(QStringLiteral("term"), QUrl::FullyDecoded);
            QJsonArray items;
            if (term.contains(QStringLiteral("acceptance"))) {
                for (const auto id : {1245620, 1245621, 99})
                    items.append(QJsonObject{{QStringLiteral("type"), QStringLiteral("app")}, {QStringLiteral("id"), id}});
            }
            return Response{200, json({{QStringLiteral("total"), items.size()}, {QStringLiteral("items"), items}})};
        }
        if (url.host() == QStringLiteral("api.steampowered.com")
                && url.path() == QStringLiteral("/IPublishedFileService/QueryFiles/v1/")
                && request.operation == GetOperation)
            return queryFiles(query);
        if (url.host() == QStringLiteral("api.steampowered.com")
                && url.path() == QStringLiteral("/ISteamRemoteStorage/GetPublishedFileDetails/v1/")
                && request.operation == PostOperation)
            return fileDetails(request.body);
        if (url.host() == QStringLiteral("fixture.steamusercontent.com")) return layoutFile(url.path());
        return std::nullopt;
    };
}
