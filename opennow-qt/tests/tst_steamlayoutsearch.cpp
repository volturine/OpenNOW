#include "acceptance/FixtureNetwork.h"
#include "input/SteamLayoutSearch.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QSignalSpy>
#include <QTest>
#include <QUrlQuery>

#include <limits>

namespace {
using Result = SteamLayoutSearch::Result;

const auto apiHost = QStringLiteral("api.steampowered.com");
const auto storeHost = QStringLiteral("store.steampowered.com");

QByteArray filesResponse(const QJsonArray &files)
{
    return QJsonDocument(QJsonObject{{QStringLiteral("response"), QJsonObject{
        {QStringLiteral("total"), files.size()}, {QStringLiteral("publishedfiledetails"), files}}}}).toJson();
}

QJsonObject file(const QString &id, const QString &title)
{
    return {{QStringLiteral("result"), 1}, {QStringLiteral("publishedfileid"), id}, {QStringLiteral("title"), title}};
}

QString queryValue(const QUrl &url, const QString &name)
{
    return QUrlQuery(url).queryItemValue(name, QUrl::FullyDecoded);
}

// The layout query a request carries, and the app it asks about.
QJsonObject inputOf(const FixtureNetwork::Request &request)
{
    return QJsonDocument::fromJson(queryValue(request.url, QStringLiteral("input_json")).toUtf8()).object();
}

QString appOf(const FixtureNetwork::Request &request)
{
    return inputOf(request).value(QStringLiteral("required_kv_tags")).toArray().first().toObject()
        .value(QStringLiteral("value")).toString();
}

QStringList ids(const QList<Result> &results)
{
    QStringList ids;
    for (const auto &result : results) ids.append(result.id);
    return ids;
}

// Steam as a search sees it: the store knows two apps for any name, and each app's layouts are
// given per test. Anything else is refused.
struct FakeSteam {
    QList<QJsonObject> storeItems{QJsonObject{{QStringLiteral("id"), 1245620}}, QJsonObject{{QStringLiteral("id"), 1245621}},
                                  QJsonObject{{QStringLiteral("id"), 7}}};
    QHash<QString, QJsonArray> files;
    QHash<QString, int> status;
    bool storeDown = false;

    FixtureNetwork::Handler handler()
    {
        return [this](const FixtureNetwork::Request &request) -> std::optional<FixtureNetwork::Response> {
            if (request.url.scheme() != QStringLiteral("https")) return std::nullopt;
            if (request.url.host() == storeHost && request.url.path() == QStringLiteral("/api/storesearch/")) {
                if (storeDown) return std::nullopt;
                QJsonArray items;
                for (const auto &item : storeItems) items.append(item);
                return FixtureNetwork::Response{200, QJsonDocument(QJsonObject{{QStringLiteral("items"), items}}).toJson()};
            }
            if (request.url.host() == apiHost && request.url.path() == QStringLiteral("/IPublishedFileService/QueryFiles/v1/")) {
                const auto app = appOf(request);
                if (status.contains(app)) return FixtureNetwork::Response{status.value(app), QByteArrayLiteral("{}")};
                if (!files.contains(app)) return std::nullopt;
                return FixtureNetwork::Response{200, filesResponse(files.value(app))};
            }
            return std::nullopt;
        };
    }
};
}

class SteamLayoutSearchTest final : public QObject
{
    Q_OBJECT

private slots:
    // Ported from the iOS client's SteamInputTests.
    void testSearchAsksForOneGamesPublicLayoutsAndReadsWhatSteamSendsBack()
    {
        auto query = SteamLayoutSearch::query(QStringLiteral("world of warcraft"), {}, QStringLiteral("controller_triton"));
        QCOMPARE(query.value(QStringLiteral("appid")).toInt(), 241100);
        QCOMPARE(query.value(QStringLiteral("filetype")).toInt(), 15);
        QCOMPARE(query.value(QStringLiteral("query_type")).toInt(), 9);
        QVERIFY(!query.contains(QStringLiteral("search_text")));
        QCOMPARE(query.value(QStringLiteral("requiredtags")).toArray(), QJsonArray{QStringLiteral("controller_triton")});
        QCOMPARE(query.value(QStringLiteral("required_kv_tags")).toArray(), (QJsonArray{
            QJsonObject{{QStringLiteral("key"), QStringLiteral("app")}, {QStringLiteral("value"), QStringLiteral("world of warcraft")}},
            QJsonObject{{QStringLiteral("key"), QStringLiteral("visibility")}, {QStringLiteral("value"), QStringLiteral("public")}}}));
        query = SteamLayoutSearch::query(QStringLiteral("1245620"), QStringLiteral(" healer "), {});
        QCOMPARE(query.value(QStringLiteral("query_type")).toInt(), 12);
        QCOMPARE(query.value(QStringLiteral("search_text")).toString(), QStringLiteral("healer"));
        QVERIFY(!query.contains(QStringLiteral("requiredtags")));

        // Steam sends numbers as text in these responses, and failed entries with no result.
        const auto response = QByteArrayLiteral(R"json(
        {"response":{"total":3,"publishedfiledetails":[
          {"result":"1","publishedfileid":"3841056311","title":"MMO layout","short_description":"For MMOs.",
           "lifetime_subscriptions":"42","tags":[{"tag":"hasactivators"},{"tag":"controller_triton"},
           {"tag":"feature_gyro"},{"tag":"feature_touchmenu"}]},
          {"result":1,"publishedfileid":"275850","title":"Official","lifetime_subscriptions":7,
           "tags":[{"tag":"controller_native"},{"tag":"controller_neptune"}]},
          {"result":"9","publishedfileid":"1"},
          {"result":"1","publishedfileid":"not-a-number"}
        ]}})json");
        const auto results = SteamLayoutSearch::parseResults(response);
        QCOMPARE(results, (QList<Result>{
            {QStringLiteral("3841056311"), QStringLiteral("MMO layout"), QStringLiteral("For MMOs."), QStringLiteral("controller_triton"),
             {QStringLiteral("gyro"), QStringLiteral("touch menu")}, false, 42},
            {QStringLiteral("275850"), QStringLiteral("Official"), {}, QStringLiteral("controller_neptune"), {}, true, 7},
        }));
        QVERIFY(SteamLayoutSearch::parseResults(QByteArrayLiteral(R"({"response":{}})")).isEmpty());
    }

    void theQueryAsksForOnePageOfLayoutsWithTheirTagsAndSummaries()
    {
        const auto query = SteamLayoutSearch::query(QStringLiteral("1245620"), {}, {});
        QCOMPARE(query.value(QStringLiteral("numperpage")).toInt(), 40);
        for (const auto field : {"return_kv_tags", "return_tags", "return_short_description"})
            QVERIFY2(query.value(QLatin1String(field)).toBool(), field);
        QCOMPARE(query.size(), 8);
        // Words that are only spaces are no words.
        QCOMPARE(SteamLayoutSearch::query(QStringLiteral("x"), QStringLiteral("   "), {}).value(QStringLiteral("query_type")).toInt(), 9);
    }

    void responsesAreReadTolerantly()
    {
        QVERIFY(SteamLayoutSearch::parseResults({}).isEmpty());
        QVERIFY(SteamLayoutSearch::parseResults(QByteArrayLiteral("<html>busy</html>")).isEmpty());
        QVERIFY(SteamLayoutSearch::parseResults(QByteArrayLiteral(R"([1,2])")).isEmpty());
        QVERIFY(SteamLayoutSearch::parseResults(QByteArrayLiteral(R"({"response":{"publishedfiledetails":"none"}})")).isEmpty());
        const auto results = SteamLayoutSearch::parseResults(QByteArrayLiteral(R"json(
        {"response":{"publishedfiledetails":[
          {"result":1,"publishedfileid":3100000001,"lifetime_subscriptions":"many",
           "tags":[{"tag":"feature_keboard"},{"tag":"feature_radialmenu"},{"tag":"feature_actionset"},
                   {"tag":"feature_modeshift"},{"tag":"feature_activator"},{"tag":"feature_mousejoystick"},
                   {"tag":"controller_ps5"},{"tag":"controller_triton"},{"tag":7},"not an object"]},
          {"result":1,"publishedfileid":"12a"},
          {"result":1,"publishedfileid":""},
          {"result":1,"publishedfileid":"-5"},
          {"result":1.5,"publishedfileid":"55"},
          {"result":"1","publishedfileid":"66","lifetime_subscriptions":"99999999999","tags":"none"},
          "not an object"
        ]}})json"));
        QCOMPARE(ids(results), (QStringList{QStringLiteral("3100000001"), QStringLiteral("66")}));
        const auto &first = results.first();
        QCOMPARE(first.title, QString());
        QCOMPARE(first.subscriptions, 0);
        // The first pad tag is the one it was made for.
        QCOMPARE(first.controllerType, QStringLiteral("controller_ps5"));
        QVERIFY(!first.usesNativeActions);
        QCOMPARE(first.features, (QStringList{QStringLiteral("keyboard"), QStringLiteral("radial menu"), QStringLiteral("action sets"),
                                              QStringLiteral("mode shift"), QStringLiteral("press types"), QStringLiteral("mousejoystick")}));
        QCOMPARE(results.at(1).subscriptions, std::numeric_limits<int>::max());
        QVERIFY(results.at(1).features.isEmpty());
        QCOMPARE(results.at(1).controllerType, QString());
    }

    void storeSearchesGiveTheirFirstTwoNumericApps()
    {
        QCOMPARE(SteamLayoutSearch::parseApps(QByteArrayLiteral(R"({"items":[{"id":1245620},{"id":620},{"id":400}]})")),
                 (QStringList{QStringLiteral("1245620"), QStringLiteral("620")}));
        // Only the first two are looked at, and only numbers are app IDs.
        QCOMPARE(SteamLayoutSearch::parseApps(QByteArrayLiteral(R"({"items":[{"id":"620"},{"id":400},{"id":500}]})")),
                 (QStringList{QStringLiteral("400")}));
        QVERIFY(SteamLayoutSearch::parseApps(QByteArrayLiteral(R"({"items":[{"id":-1},{"id":1.5}]})")).isEmpty());
        QVERIFY(SteamLayoutSearch::parseApps(QByteArrayLiteral(R"({"total":0})")).isEmpty());
        QVERIFY(SteamLayoutSearch::parseApps(QByteArrayLiteral("not json")).isEmpty());
    }

    void aSearchAsksForTheNameThenTheGamesItMatchesBestFirstWithoutRepeats()
    {
        FakeSteam steam;
        steam.files.insert(QStringLiteral("world of warcraft"), QJsonArray{file(QStringLiteral("100001"), QStringLiteral("Shortcut"))});
        steam.files.insert(QStringLiteral("1245620"), QJsonArray{file(QStringLiteral("100002"), QStringLiteral("Healer")),
                                                                 file(QStringLiteral("100001"), QStringLiteral("Shortcut again"))});
        steam.files.insert(QStringLiteral("1245621"), QJsonArray{file(QStringLiteral("100003"), QStringLiteral("Tank")),
                                                                 file(QStringLiteral("100002"), QStringLiteral("Healer"))});
        FixtureNetwork network(steam.handler());
        SteamLayoutSearch search(nullptr, &network);
        QSignalSpy searching(&search, &SteamLayoutSearch::searchingChanged);
        QVERIFY(!search.searched());

        search.search(QStringLiteral("  World of Warcraft "), QStringLiteral("C++ & co=1"), QStringLiteral("controller_triton"),
                      QStringLiteral(" KEY123 "));
        QVERIFY(search.searching());
        QTRY_VERIFY(!search.searching());
        QCOMPARE(searching.count(), 2);
        QVERIFY(search.searched());
        QCOMPARE(search.failure(), QString());
        QCOMPARE(ids(search.resultList()), (QStringList{QStringLiteral("100001"), QStringLiteral("100002"), QStringLiteral("100003")}));
        QCOMPARE(search.resultList().first().title, QStringLiteral("Shortcut"));
        QCOMPARE(search.results().size(), 3);
        QCOMPARE(search.results().at(1).toMap().value(QStringLiteral("title")).toString(), QStringLiteral("Healer"));

        const auto &requests = network.requests();
        QCOMPARE(requests.size(), 4);
        const auto &store = requests.at(0);
        QCOMPARE(store.url.host(), storeHost);
        QCOMPARE(store.operation, QNetworkAccessManager::GetOperation);
        QCOMPARE(queryValue(store.url, QStringLiteral("term")), QStringLiteral("world of warcraft"));
        QCOMPARE(queryValue(store.url, QStringLiteral("cc")), QStringLiteral("us"));
        QCOMPARE(queryValue(store.url, QStringLiteral("l")), QStringLiteral("en"));
        QVERIFY2(!store.url.toString().contains(QStringLiteral("KEY123")), "the key goes only to the query service");
        const QStringList apps{QStringLiteral("world of warcraft"), QStringLiteral("1245620"), QStringLiteral("1245621")};
        for (int index = 1; index < 4; ++index) {
            const auto &request = requests.at(index);
            QCOMPARE(request.url.scheme(), QStringLiteral("https"));
            QCOMPARE(request.url.host(), apiHost);
            QCOMPARE(request.url.path(), QStringLiteral("/IPublishedFileService/QueryFiles/v1/"));
            QCOMPARE(request.operation, QNetworkAccessManager::GetOperation);
            QCOMPARE(queryValue(request.url, QStringLiteral("key")), QStringLiteral("KEY123"));
            QCOMPARE(appOf(request), apps.at(index - 1));
            // Signs that mean something in a URL stay part of the words.
            QCOMPARE(inputOf(request).value(QStringLiteral("search_text")).toString(), QStringLiteral("C++ & co=1"));
            QCOMPARE(inputOf(request).value(QStringLiteral("requiredtags")).toArray(), QJsonArray{QStringLiteral("controller_triton")});
        }
        for (const auto &request : requests) QCOMPARE(request.transferTimeout, SteamLayoutSearch::requestTimeoutMs);
        QCOMPARE(SteamLayoutSearch::requestTimeoutMs, 20'000);
    }

    void aGameNotOnSteamIsStillSearchedByName()
    {
        FakeSteam steam;
        steam.storeItems.clear();
        steam.files.insert(QStringLiteral("my shortcut"), QJsonArray{file(QStringLiteral("200001"), QStringLiteral("Mine"))});
        FixtureNetwork network(steam.handler());
        SteamLayoutSearch search(nullptr, &network);
        search.search(QStringLiteral("My Shortcut"), {}, {}, QStringLiteral("KEY"));
        QTRY_VERIFY(!search.searching());
        QCOMPARE(ids(search.resultList()), QStringList{QStringLiteral("200001")});
        QCOMPARE(network.requests().size(), 2);

        // Without the store at all, the name alone is asked.
        steam.storeDown = true;
        search.search(QStringLiteral("My Shortcut"), {}, {}, QStringLiteral("KEY"));
        QTRY_VERIFY(!search.searching());
        QCOMPARE(ids(search.resultList()), QStringList{QStringLiteral("200001")});
        QCOMPARE(search.failure(), QString());
        QCOMPARE(network.requests().size(), 4);
    }

    void aRejectedKeyIsReportedAndEndsTheSearch_data()
    {
        QTest::addColumn<int>("status");
        QTest::newRow("401") << 401;
        QTest::newRow("403") << 403;
    }

    void aRejectedKeyIsReportedAndEndsTheSearch()
    {
        QFETCH(int, status);
        FakeSteam steam;
        steam.files.insert(QStringLiteral("game"), QJsonArray{file(QStringLiteral("300001"), QStringLiteral("Found"))});
        steam.status.insert(QStringLiteral("1245620"), status);
        steam.files.insert(QStringLiteral("1245621"), QJsonArray{});
        FixtureNetwork network(steam.handler());
        SteamLayoutSearch search(nullptr, &network);
        QSignalSpy failure(&search, &SteamLayoutSearch::failureChanged);
        search.search(QStringLiteral("Game"), {}, {}, QStringLiteral("BADKEY"));
        QTRY_VERIFY(!search.searching());
        QCOMPARE(search.failure(), QStringLiteral("key-rejected"));
        QVERIFY(search.resultList().isEmpty());
        QCOMPARE(network.requests().size(), 3);
        QVERIFY(failure.count() >= 1);

        // A later search that works clears the failure.
        steam.status.clear();
        steam.files.insert(QStringLiteral("1245620"), QJsonArray{});
        search.search(QStringLiteral("Game"), {}, {}, QStringLiteral("GOODKEY"));
        QVERIFY(search.failure().isEmpty());
        QTRY_VERIFY(!search.searching());
        QCOMPARE(ids(search.resultList()), QStringList{QStringLiteral("300001")});
    }

    void aNetworkFailureIsReportedWithItsReason()
    {
        FakeSteam steam;
        steam.files.insert(QStringLiteral("game"), QJsonArray{file(QStringLiteral("400001"), QStringLiteral("Found"))});
        // The two apps' queries are refused by the fake network.
        FixtureNetwork network(steam.handler());
        SteamLayoutSearch search(nullptr, &network);
        search.search(QStringLiteral("Game"), {}, {}, QStringLiteral("KEY"));
        QTRY_VERIFY(!search.searching());
        QCOMPARE(search.failure(), QStringLiteral("network"));
        QVERIFY(search.failureDetail().contains(apiHost));
        QVERIFY(search.resultList().isEmpty());
        QCOMPARE(network.requests().size(), 3);

        // A server error is a failure too, not an empty answer.
        steam.status.insert(QStringLiteral("game"), 500);
        search.search(QStringLiteral("Game"), {}, {}, QStringLiteral("SECRET42"));
        QTRY_VERIFY(!search.searching());
        QCOMPARE(search.failure(), QStringLiteral("network"));
        // Qt's wording names the URL; the key in it is not repeated.
        QVERIFY2(search.failureDetail().contains(QStringLiteral("server replied: 500")), qPrintable(search.failureDetail()));
        QVERIFY2(!search.failureDetail().contains(QStringLiteral("SECRET42")), qPrintable(search.failureDetail()));
    }

    void nothingIsAskedWithoutAGameAndAKeyOrWhileASearchRuns()
    {
        FakeSteam steam;
        steam.files.insert(QStringLiteral("game"), QJsonArray{});
        steam.files.insert(QStringLiteral("1245620"), QJsonArray{});
        steam.files.insert(QStringLiteral("1245621"), QJsonArray{});
        FixtureNetwork network(steam.handler());
        SteamLayoutSearch search(nullptr, &network);
        QSignalSpy searching(&search, &SteamLayoutSearch::searchingChanged);
        search.search({}, {}, {}, QStringLiteral("KEY"));
        search.search(QStringLiteral("   "), {}, {}, QStringLiteral("KEY"));
        search.search(QStringLiteral("Game"), {}, {}, {});
        search.search(QStringLiteral("Game"), {}, {}, QStringLiteral("  "));
        QCoreApplication::processEvents();
        QVERIFY(network.requests().isEmpty());
        QCOMPARE(searching.count(), 0);
        QVERIFY(!search.searched());

        search.search(QStringLiteral("Game"), {}, {}, QStringLiteral("KEY"));
        search.search(QStringLiteral("Other"), {}, {}, QStringLiteral("KEY"));
        QTRY_VERIFY(!search.searching());
        QCOMPARE(network.requests().size(), 4);
        QCOMPARE(queryValue(network.requests().first().url, QStringLiteral("term")), QStringLiteral("game"));
        // An empty answer is an answer.
        QVERIFY(search.searched());
        QVERIFY(search.resultList().isEmpty());
        QVERIFY(search.failure().isEmpty());
    }

    void clearingForgetsTheLastAnswerAndStopsASearchInProgress()
    {
        FakeSteam steam;
        steam.files.insert(QStringLiteral("game"), QJsonArray{file(QStringLiteral("500001"), QStringLiteral("Old"))});
        steam.files.insert(QStringLiteral("1245620"), QJsonArray{});
        steam.files.insert(QStringLiteral("1245621"), QJsonArray{});
        FixtureNetwork network(steam.handler());
        SteamLayoutSearch search(nullptr, &network);
        search.search(QStringLiteral("Game"), {}, {}, QStringLiteral("KEY"));
        QTRY_VERIFY(!search.searching());
        QCOMPARE(ids(search.resultList()), QStringList{QStringLiteral("500001")});

        // A newly shown search starts empty: no results, and no empty answer either.
        QSignalSpy results(&search, &SteamLayoutSearch::resultsChanged);
        QSignalSpy searching(&search, &SteamLayoutSearch::searchingChanged);
        search.clear();
        QVERIFY(search.resultList().isEmpty());
        QVERIFY(!search.searched());
        QCOMPARE(results.count(), 1);
        QCOMPARE(searching.count(), 1);

        // A failure is forgotten too.
        steam.status.insert(QStringLiteral("game"), 403);
        search.search(QStringLiteral("Game"), {}, {}, QStringLiteral("KEY"));
        QTRY_VERIFY(!search.searching());
        QCOMPARE(search.failure(), QStringLiteral("key-rejected"));
        search.clear();
        QVERIFY(search.failure().isEmpty());
        QVERIFY(search.failureDetail().isEmpty());
        steam.status.clear();

        // A search in progress is stopped, and what it would have found never arrives.
        search.search(QStringLiteral("Game"), {}, {}, QStringLiteral("KEY"));
        QVERIFY(search.searching());
        const auto asked = network.requests().size();
        search.clear();
        QVERIFY(!search.searching());
        QTest::qWait(50);
        QCOMPARE(network.requests().size(), asked);
        QVERIFY(search.resultList().isEmpty());
        QVERIFY(!search.searched());

        // The next search works as usual.
        search.search(QStringLiteral("Game"), {}, {}, QStringLiteral("KEY"));
        QTRY_VERIFY(!search.searching());
        QCOMPARE(ids(search.resultList()), QStringList{QStringLiteral("500001")});
    }

    void fixtureSteamAnswersTheAcceptanceGameAndRefusesEverythingElse()
    {
        FixtureNetwork network(FixtureNetwork::steamFixtures());
        SteamLayoutSearch search(nullptr, &network);
        search.search(QStringLiteral("Acceptance Quest"), {}, {}, QStringLiteral("KEY"));
        QTRY_VERIFY(!search.searching());
        QCOMPARE(ids(search.resultList()), (QStringList{QStringLiteral("3100000001"), QStringLiteral("3100000002"),
                                                        QStringLiteral("3100000003"), QStringLiteral("3100000004")}));
        QVERIFY(search.resultList().at(2).usesNativeActions);
        search.search(QStringLiteral("Acceptance Quest"), {}, QStringLiteral("controller_neptune"), QStringLiteral("KEY"));
        QTRY_VERIFY(!search.searching());
        QCOMPARE(ids(search.resultList()), (QStringList{QStringLiteral("3100000003"), QStringLiteral("3100000004")}));
        search.search(QStringLiteral("Acceptance Quest"), {}, {}, QStringLiteral("rejected"));
        QTRY_VERIFY(!search.searching());
        QCOMPARE(search.failure(), QStringLiteral("key-rejected"));

        QNetworkRequest elsewhere(QUrl(QStringLiteral("https://example.com/")));
        auto *reply = network.get(elsewhere);
        QSignalSpy finished(reply, &QNetworkReply::finished);
        QVERIFY(finished.wait());
        QCOMPARE(reply->error(), QNetworkReply::ConnectionRefusedError);
        reply->deleteLater();
    }
};

QTEST_GUILESS_MAIN(SteamLayoutSearchTest)
#include "tst_steamlayoutsearch.moc"
