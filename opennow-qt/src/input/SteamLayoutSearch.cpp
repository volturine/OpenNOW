#include "input/SteamLayoutSearch.h"

#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QUrl>

#include <algorithm>
#include <cmath>
#include <limits>
#include <utility>

namespace {
const auto queryFilesUrl = QStringLiteral("https://api.steampowered.com/IPublishedFileService/QueryFiles/v1/");
const auto storeSearchUrl = QStringLiteral("https://store.steampowered.com/api/storesearch/");
const auto controllerPrefix = QStringLiteral("controller_");
const auto nativeActionsTag = QStringLiteral("controller_native");
const auto featurePrefix = QStringLiteral("feature_");

// Steam sends numbers as text in these responses, so either is read as text.
QString text(const QJsonValue &value)
{
    if (value.isString()) return value.toString();
    if (!value.isDouble()) return {};
    const auto number = value.toDouble();
    constexpr double exact = 9'007'199'254'740'992.0;
    if (std::isfinite(number) && std::trunc(number) == number && std::fabs(number) <= exact)
        return QString::number(static_cast<qint64>(number));
    return QString::number(number);
}

bool digitsOnly(const QString &value)
{
    return !value.isEmpty() && std::all_of(value.cbegin(), value.cend(), [](QChar character) {
        return character >= u'0' && character <= u'9';
    });
}

// A URL with its query items fully encoded: '+', '&' and '=' in a value stay part of it.
QUrl withQuery(const QString &base, const QList<std::pair<QString, QString>> &items)
{
    QByteArray query;
    for (const auto &[name, value] : items) {
        if (!query.isEmpty()) query.append('&');
        query.append(QUrl::toPercentEncoding(name)).append('=').append(QUrl::toPercentEncoding(value));
    }
    QUrl url(base);
    url.setQuery(QString::fromLatin1(query), QUrl::StrictMode);
    return url;
}

QNetworkRequest request(const QUrl &url)
{
    QNetworkRequest request(url);
    request.setTransferTimeout(SteamLayoutSearch::requestTimeoutMs);
    return request;
}
}

SteamLayoutSearch::SteamLayoutSearch(QObject *parent, QNetworkAccessManager *network)
    : QObject(parent), m_network(network)
{
    if (!m_network) m_network = new QNetworkAccessManager(this);
}

QVariantList SteamLayoutSearch::results() const
{
    QVariantList list;
    for (const auto &result : m_results) {
        list.append(QVariantMap{
            {QStringLiteral("id"), result.id},
            {QStringLiteral("title"), result.title},
            {QStringLiteral("summary"), result.summary},
            {QStringLiteral("controllerType"), result.controllerType},
            {QStringLiteral("features"), result.features},
            {QStringLiteral("usesNativeActions"), result.usesNativeActions},
            {QStringLiteral("subscriptions"), result.subscriptions},
        });
    }
    return list;
}

QJsonObject SteamLayoutSearch::query(const QString &app, const QString &text, const QString &controllerType)
{
    QJsonObject query{
        {QStringLiteral("appid"), layoutsApp},
        {QStringLiteral("filetype"), controllerBindings},
        {QStringLiteral("numperpage"), pageSize},
        {QStringLiteral("return_kv_tags"), true},
        {QStringLiteral("return_tags"), true},
        {QStringLiteral("return_short_description"), true},
        {QStringLiteral("required_kv_tags"), QJsonArray{
            QJsonObject{{QStringLiteral("key"), QStringLiteral("app")}, {QStringLiteral("value"), app}},
            QJsonObject{{QStringLiteral("key"), QStringLiteral("visibility")}, {QStringLiteral("value"), QStringLiteral("public")}},
        }},
    };
    const auto words = text.trimmed();
    // 12 ranks by how well the text matches; 9 by how many people have used the layout.
    query.insert(QStringLiteral("query_type"), words.isEmpty() ? 9 : 12);
    if (!words.isEmpty()) query.insert(QStringLiteral("search_text"), words);
    if (!controllerType.isEmpty()) query.insert(QStringLiteral("requiredtags"), QJsonArray{controllerType});
    return query;
}

QList<SteamLayoutSearch::Result> SteamLayoutSearch::parseResults(const QByteArray &response)
{
    QList<Result> results;
    const auto files = QJsonDocument::fromJson(response).object()
        .value(QStringLiteral("response")).toObject()
        .value(QStringLiteral("publishedfiledetails")).toArray();
    for (const auto &value : files) {
        const auto file = value.toObject();
        const auto id = text(file.value(QStringLiteral("publishedfileid")));
        if (text(file.value(QStringLiteral("result"))) != QStringLiteral("1") || !digitsOnly(id)) continue;
        QStringList tags;
        for (const auto &tag : file.value(QStringLiteral("tags")).toArray())
            tags.append(text(tag.toObject().value(QStringLiteral("tag"))));
        Result result;
        result.id = id;
        result.title = text(file.value(QStringLiteral("title")));
        result.summary = text(file.value(QStringLiteral("short_description")));
        for (const auto &tag : std::as_const(tags)) {
            if (result.controllerType.isEmpty() && tag.startsWith(controllerPrefix) && tag != nativeActionsTag)
                result.controllerType = tag;
            if (tag.startsWith(featurePrefix)) result.features.append(featureName(tag.mid(featurePrefix.size())));
        }
        result.usesNativeActions = tags.contains(nativeActionsTag);
        bool ok = false;
        const auto subscriptions = text(file.value(QStringLiteral("lifetime_subscriptions"))).toLongLong(&ok);
        result.subscriptions = ok ? static_cast<int>(std::clamp<qlonglong>(subscriptions, 0, std::numeric_limits<int>::max())) : 0;
        results.append(result);
    }
    return results;
}

QStringList SteamLayoutSearch::parseApps(const QByteArray &response)
{
    QStringList apps;
    const auto items = QJsonDocument::fromJson(response).object().value(QStringLiteral("items")).toArray();
    for (qsizetype index = 0; index < items.size() && index < appsPerName; ++index) {
        // The store sends its app IDs as numbers.
        const auto id = items.at(index).toObject().value(QStringLiteral("id"));
        if (id.isDouble() && digitsOnly(text(id))) apps.append(text(id));
    }
    return apps;
}

QString SteamLayoutSearch::featureName(const QString &tag)
{
    static const QHash<QString, QString> names{
        {QStringLiteral("keboard"), QStringLiteral("keyboard")},
        {QStringLiteral("touchmenu"), QStringLiteral("touch menu")},
        {QStringLiteral("radialmenu"), QStringLiteral("radial menu")},
        {QStringLiteral("actionset"), QStringLiteral("action sets")},
        {QStringLiteral("modeshift"), QStringLiteral("mode shift")},
        {QStringLiteral("activator"), QStringLiteral("press types")},
    };
    return names.value(tag, tag);
}

void SteamLayoutSearch::search(const QString &game, const QString &text, const QString &controllerType, const QString &key)
{
    const auto name = game.trimmed().toLower();
    const auto trimmedKey = key.trimmed();
    if (m_searching || name.isEmpty() || trimmedKey.isEmpty()) return;
    m_searching = true;
    m_text = text;
    m_controllerType = controllerType;
    m_key = trimmedKey;
    m_found.clear();
    m_candidates = {name};
    if (!m_failure.isEmpty()) {
        m_failure.clear();
        m_failureDetail.clear();
        emit failureChanged();
    }
    emit searchingChanged();
    lookUpApps(name);
}

void SteamLayoutSearch::lookUpApps(const QString &name)
{
    auto *reply = m_network->get(request(withQuery(storeSearchUrl, {
        {QStringLiteral("term"), name}, {QStringLiteral("cc"), QStringLiteral("us")}, {QStringLiteral("l"), QStringLiteral("en")}})));
    m_reply = reply;
    connect(reply, &QNetworkReply::finished, this, [this, reply, generation = m_generation] {
        reply->deleteLater();
        if (generation != m_generation) return;
        // Without the store's answer the name alone is still searched.
        if (reply->error() == QNetworkReply::NoError) m_candidates.append(parseApps(reply->readAll()));
        queryNext();
    });
}

void SteamLayoutSearch::queryNext()
{
    if (m_candidates.isEmpty()) {
        finish();
        return;
    }
    const auto app = m_candidates.takeFirst();
    const auto input = QJsonDocument(query(app, m_text, m_controllerType)).toJson(QJsonDocument::Compact);
    auto *reply = m_network->get(request(withQuery(queryFilesUrl, {
        {QStringLiteral("key"), m_key}, {QStringLiteral("input_json"), QString::fromUtf8(input)}})));
    m_reply = reply;
    connect(reply, &QNetworkReply::finished, this, [this, reply, generation = m_generation] {
        reply->deleteLater();
        if (generation != m_generation) return;
        const auto status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        if (status == 401 || status == 403) {
            finish(QStringLiteral("key-rejected"));
            return;
        }
        if (reply->error() != QNetworkReply::NoError) {
            // Qt names the URL in some errors; the key in its query is not shown.
            auto detail = reply->errorString();
            detail.replace(QString::fromLatin1(QUrl::toPercentEncoding(m_key)), QStringLiteral("…"));
            detail.replace(m_key, QStringLiteral("…"));
            finish(QStringLiteral("network"), detail);
            return;
        }
        for (const auto &result : parseResults(reply->readAll())) {
            const auto known = std::any_of(m_found.cbegin(), m_found.cend(), [&](const Result &found) { return found.id == result.id; });
            if (!known) m_found.append(result);
        }
        queryNext();
    });
}

void SteamLayoutSearch::clear()
{
    const auto wasSearching = m_searching;
    const auto hadResults = !m_results.isEmpty();
    const auto hadFailure = !m_failure.isEmpty() || !m_failureDetail.isEmpty();
    const auto wasSearched = m_searched;
    ++m_generation;
    if (m_reply) m_reply->abort();
    m_reply.clear();
    m_candidates.clear();
    m_found.clear();
    m_key.clear();
    m_results.clear();
    m_failure.clear();
    m_failureDetail.clear();
    m_searching = false;
    m_searched = false;
    if (hadResults) emit resultsChanged();
    if (hadFailure) emit failureChanged();
    if (wasSearching || wasSearched) emit searchingChanged();
}

void SteamLayoutSearch::finish(QString failure, QString detail)
{
    m_reply.clear();
    m_candidates.clear();
    m_key.clear();
    m_results = failure.isEmpty() ? std::exchange(m_found, {}) : QList<Result>();
    m_found.clear();
    m_failure = std::move(failure);
    m_failureDetail = std::move(detail);
    m_searching = false;
    m_searched = true;
    emit resultsChanged();
    emit failureChanged();
    emit searchingChanged();
}
