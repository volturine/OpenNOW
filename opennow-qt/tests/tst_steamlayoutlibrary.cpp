#include "acceptance/FixtureNetwork.h"
#include "input/SteamLayoutLibrary.h"

#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QUrlQuery>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTest>

namespace {
const auto layoutText = QStringLiteral(R"vdf(
"controller_mappings"
{
    "title" "Library Layout"
    "controller_type" "controller_triton"
    "group" { "id" "0" "mode" "four_buttons" "inputs" { "button_a" { "activators" { "Full_Press" { "bindings" { "binding" "key_press Q" } } } } } }
    "group" { "id" "1" "mode" "switches" "inputs" { "button_back_left" { "activators" { "Full_Press" { "bindings" { "binding" "controller_action SHOW_KEYBOARD" } } } } } }
    "preset" { "id" "0" "name" "Default" "group_source_bindings" { "0" "button_diamond active" "1" "switch active" } }
}
)vdf");

// Two action sets and a layer, a mode shift, a long press, a toggle, a label and menu items whose
// numbers do not sort as text.
const auto detailedText = QStringLiteral(R"vdf(
"controller_mappings"
{
    "title" "Detailed"
    "controller_type" "controller_triton"
    "actions" { "Default" { "title" "On Foot" } "Preset_1000002" { "title" "Flying" } }
    "action_layers" { "Preset_1000001" { "title" "Bumper Layer" } }
    "group" { "id" "0" "mode" "four_buttons" "inputs" {
        "button_a" { "activators" { "Full_Press" { "bindings" { "binding" "key_press SPACE, Jump" } } } }
        "button_x" { "activators" { "Full_Press" { "bindings" { "binding" "key_press 1" } } "Long_Press" { "bindings" { "binding" "key_press 2" } } } } } }
    "group" { "id" "1" "mode" "switches" "inputs" {
        "left_bumper" { "activators" { "Full_Press" { "bindings" { "binding" "controller_action hold_layer 2 0 0" } } } }
        "right_bumper" { "activators" { "Full_Press" { "bindings" { "binding" "key_press LEFT_SHIFT" } "settings" { "toggle" "1" } } } }
        "button_escape" { "activators" { "Full_Press" { "bindings" { "binding" "controller_action CHANGE_PRESET 3 0 0" } } } }
        "button_back_right_upper" { "activators" { "Full_Press" { "bindings" { "binding" "mode_shift left_trackpad 5" } } } } } }
    "group" { "id" "2" "mode" "four_buttons" "inputs" { "button_b" { "activators" { "Full_Press" { "bindings" { "binding" "key_press 9" } } } } } }
    "group" { "id" "3" "mode" "trigger" "inputs" { "click" { "activators" { "Full_Press" { "bindings" { "binding" "mouse_button RIGHT" } } } } } }
    "group" { "id" "4" "mode" "scrollwheel" "inputs" { "scroll_clockwise" { "activators" { "Full_Press" { "bindings" { "binding" "mouse_wheel SCROLL_DOWN" } } } } } }
    "group" { "id" "5" "mode" "radial_menu" "name" "Mounts" "inputs" { } }
    "group" { "id" "6" "mode" "touch_menu" "name" "Wheel" "inputs" {
        "touch_menu_button_10" { "activators" { "Full_Press" { "bindings" { "binding" "key_press K" } } } }
        "touch_menu_button_2" { "activators" { "Full_Press" { "bindings" { "binding" "key_press L" } } } }
        "touch_menu_button_0" { "activators" { "Full_Press" { "bindings" { "binding" "key_press M" } } } } } }
    "preset" { "id" "0" "name" "Default" "group_source_bindings" { "0" "button_diamond active" "1" "switch active" "3" "right_trigger active" "4" "left_trackpad active" "5" "left_trackpad inactive modeshift" } }
    "preset" { "id" "1" "name" "Preset_1000001" "group_source_bindings" { "2" "button_diamond active" } }
    "preset" { "id" "2" "name" "Preset_1000002" "group_source_bindings" { "6" "left_trackpad active" } }
}
)vdf");

// An input key the pad never reports, written as markup (no "//" in a raw string: moc reads it as a comment).
const auto oddNamesText = QStringLiteral(R"vdf(
"controller_mappings"
{
    "title" "Odd Names"
    "controller_type" "controller_triton"
    "actions" { "Default" { "title" "On Foot" } }
    "group" { "id" "0" "mode" "four_buttons" "inputs" {
        "button_a" { "activators" { "Full_Press" { "bindings" { "binding" "key_press SPACE" } } } }
        "<img src=example.invalid/x.png>" { "activators" { "Full_Press" { "bindings" { "binding" "key_press 1" } } } } } }
    "preset" { "id" "0" "name" "Default" "group_source_bindings" { "0" "button_diamond active" } }
}
)vdf");

QList<SteamInput::Config::Binding> bindingsOf(const SteamInput::Config &layout, int set, SteamInput::Config::Source source,
                                              const QString &input)
{
    const auto group = layout.groups.find(layout.sets.at(set).groups.at(source));
    if (group == layout.groups.end()) return {};
    const auto found = group->second.inputs.find(input);
    if (found == group->second.inputs.end() || found->second.isEmpty()) return {};
    return found->second.first().bindings;
}

QStringList inputNames(const QVariantMap &section)
{
    QStringList names;
    for (const auto &input : section.value(QStringLiteral("inputs")).toList()) names.append(input.toMap().value(QStringLiteral("input")).toString());
    return names;
}

QVariantMap inputNamed(const QVariantMap &section, const QString &name)
{
    for (const auto &input : section.value(QStringLiteral("inputs")).toList()) {
        if (input.toMap().value(QStringLiteral("input")).toString() == name) return input.toMap();
    }
    return {};
}

QVariantMap firstBinding(const QVariantMap &input, int activator = 0)
{
    const auto activators = input.value(QStringLiteral("activators")).toList();
    if (activator >= activators.size()) return {};
    const auto bindings = activators.at(activator).toMap().value(QStringLiteral("bindings")).toList();
    return bindings.isEmpty() ? QVariantMap() : bindings.first().toMap();
}

// Steam's file details service and its download host, answering one layout ID.
struct FakeWorkshop {
    QString id = QStringLiteral("2866090215");
    int result = 1;
    int app = 241100;
    QString fileUrl = QStringLiteral("https://cloud-3.steamusercontent.com/ugc/2866090215/layout");
    QByteArray file = layoutText.toUtf8();
    bool detailsDown = false;

    FixtureNetwork::Handler handler()
    {
        return [this](const FixtureNetwork::Request &request) -> std::optional<FixtureNetwork::Response> {
            if (request.url == QUrl(QStringLiteral("https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/"))) {
                if (detailsDown) return std::nullopt;
                const auto asked = QUrlQuery(QString::fromUtf8(request.body)).queryItemValue(QStringLiteral("publishedfileids[0]"));
                QJsonObject details{{QStringLiteral("result"), asked == id ? result : 9}, {QStringLiteral("publishedfileid"), asked}};
                if (asked == id) {
                    details.insert(QStringLiteral("consumer_app_id"), app);
                    details.insert(QStringLiteral("title"), QStringLiteral("Workshop Title"));
                    details.insert(QStringLiteral("file_url"), fileUrl);
                }
                return FixtureNetwork::Response{200, QJsonDocument(QJsonObject{{QStringLiteral("response"), QJsonObject{
                    {QStringLiteral("publishedfiledetails"), QJsonArray{details}}}}}).toJson()};
            }
            if (request.url == QUrl(fileUrl) && request.url.host().endsWith(QStringLiteral("steamusercontent.com")))
                return FixtureNetwork::Response{200, file};
            return std::nullopt;
        };
    }
};
}

using Source = SteamInput::Config::Source;
using Binding = SteamInput::Config::Binding;

class SteamLayoutLibraryTest final : public QObject
{
    Q_OBJECT

private slots:
    void workshopIdentifiersAreFoundInLinksAndPlainNumbers()
    {
        QCOMPARE(SteamLayoutLibrary::workshopId(QStringLiteral("steam://controllerconfig/413080/2866090215")),
                 QStringLiteral("2866090215"));
        QCOMPARE(SteamLayoutLibrary::workshopId(
                     QStringLiteral("https://steamcommunity.com/sharedfiles/filedetails/?id=2866090215&searchtext=")),
                 QStringLiteral("2866090215"));
        QCOMPARE(SteamLayoutLibrary::workshopId(QStringLiteral("  2866090215 ")), QStringLiteral("2866090215"));
        QVERIFY(SteamLayoutLibrary::workshopId(QStringLiteral("steam://controllerconfig/42/7")).isEmpty());
        QVERIFY(SteamLayoutLibrary::workshopId(QStringLiteral("no numbers here")).isEmpty());
    }

    void importedLayoutsAreKeptAcrossLaunches()
    {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        QString id;
        {
            SteamLayoutLibrary library(nullptr, directory.path());
            QSignalSpy changed(&library, &SteamLayoutLibrary::layoutsChanged);
            QSignalSpy imported(&library, &SteamLayoutLibrary::layoutImported);
            QVERIFY(library.importText(QStringLiteral("nothing useful")).isEmpty());
            QCOMPARE(library.message(), QStringLiteral("That file is not a Steam Input layout."));
            QVERIFY(library.layouts().isEmpty());

            id = library.importText(layoutText, QStringLiteral("2866090215"), QStringLiteral("Fallback"));
            QVERIFY(!id.isEmpty());
            QCOMPARE(changed.size(), 1);
            QCOMPARE(imported.last().at(0).toString(), id);
            const auto entry = library.layouts().first().toMap();
            QCOMPARE(entry.value(QStringLiteral("title")).toString(), QStringLiteral("Library Layout"));
            QCOMPARE(entry.value(QStringLiteral("controllerType")).toString(), QStringLiteral("controller_triton"));
            // What the layout uses that has no meaning outside Steam is told to the player.
            QCOMPARE(entry.value(QStringLiteral("notes")).toStringList().size(), 1);
            QVERIFY(library.message().contains(QStringLiteral("show_keyboard")));
            // The same Workshop layout imported again replaces the first copy.
            QCOMPARE(library.importText(layoutText, QStringLiteral("2866090215")), id);
            QCOMPARE(library.layouts().size(), 1);
            QCOMPARE(library.config(id)->title, QStringLiteral("Library Layout"));
            QVERIFY(!library.config(QStringLiteral("missing")).has_value());
        }
        SteamLayoutLibrary reopened(nullptr, directory.path());
        QCOMPARE(reopened.layouts().size(), 1);
        QVERIFY(reopened.config(id).has_value());
        reopened.remove(id);
        QVERIFY(reopened.layouts().isEmpty());
        QVERIFY(!reopened.config(id).has_value());
        QVERIFY(SteamLayoutLibrary(nullptr, directory.path()).layouts().isEmpty());
    }

    void reBindingsApplyPersistAndCanBeUndone()
    {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        QString id;
        {
            SteamLayoutLibrary library(nullptr, directory.path());
            id = library.importText(detailedText);
            QVERIFY(!id.isEmpty());
            QSignalSpy overrides(&library, &SteamLayoutLibrary::overridesChanged);
            QSignalSpy layouts(&library, &SteamLayoutLibrary::layoutsChanged);
            library.setOverride(id, 0, QStringLiteral("button_diamond"), QStringLiteral("button_a"), QStringLiteral("key:87"));
            QCOMPARE(overrides.size(), 1);
            QCOMPARE(overrides.last().at(0).toString(), id);
            // The list of layouts is unchanged, so the screens showing it keep their state.
            QCOMPARE(layouts.size(), 0);
            // The same choice again changes nothing.
            library.setOverride(id, 0, QStringLiteral("button_diamond"), QStringLiteral("button_a"), QStringLiteral("key:87"));
            QCOMPARE(overrides.size(), 1);
            // Only that input in that set: the layer and the other inputs are as published.
            const auto running = library.config(id);
            QVERIFY(running.has_value());
            QVERIFY(bindingsOf(*running, 0, Source::ButtonDiamond, QStringLiteral("button_a")) == QList<Binding>{Binding::key(0x57)});
            QVERIFY(bindingsOf(*running, 0, Source::ButtonDiamond, QStringLiteral("button_x")) == QList<Binding>{Binding::key(0x31)});
            QVERIFY(bindingsOf(*running, 1, Source::ButtonDiamond, QStringLiteral("button_b")) == QList<Binding>{Binding::key(0x39)});

            // What cannot be stored is refused without a change.
            library.setOverride(id, 0, QStringLiteral("nowhere"), QStringLiteral("button_a"), QStringLiteral("key:81"));
            library.setOverride(id, 0, QStringLiteral("button_diamond"), QStringLiteral("button a"), QStringLiteral("key:81"));
            library.setOverride(id, 0, QStringLiteral("button_diamond"), QStringLiteral("button_a"), QStringLiteral("key:999"));
            library.setOverride(id, 9, QStringLiteral("button_diamond"), QStringLiteral("button_a"), QStringLiteral("key:81"));
            library.setOverride(id, 0, QStringLiteral("opennow_system"), QStringLiteral("steam"), QStringLiteral("app:stats"));
            library.setOverride(QStringLiteral("missing"), 0, QStringLiteral("button_diamond"), QStringLiteral("button_a"), QStringLiteral("key:81"));
            QCOMPARE(overrides.size(), 1);
            library.setOverride(id, 2, QStringLiteral("left_trackpad"), QStringLiteral("click"), QStringLiteral("app:stats"));
            QCOMPARE(overrides.size(), 2);
        }
        {
            SteamLayoutLibrary reopened(nullptr, directory.path());
            const auto running = reopened.config(id);
            QVERIFY(running.has_value());
            QVERIFY(bindingsOf(*running, 0, Source::ButtonDiamond, QStringLiteral("button_a")) == QList<Binding>{Binding::key(0x57)});
            QVERIFY(bindingsOf(*running, 2, Source::LeftTrackpad, QStringLiteral("click")) == QList<Binding>{Binding::shortcut(SteamInput::Shortcut::Stats)});
            // An empty token puts the published binding back.
            QSignalSpy overrides(&reopened, &SteamLayoutLibrary::overridesChanged);
            reopened.setOverride(id, 0, QStringLiteral("button_diamond"), QStringLiteral("button_a"), {});
            QCOMPARE(overrides.size(), 1);
            reopened.setOverride(id, 0, QStringLiteral("button_diamond"), QStringLiteral("button_a"), {});
            QCOMPARE(overrides.size(), 1);
            QVERIFY(bindingsOf(*reopened.config(id), 0, Source::ButtonDiamond, QStringLiteral("button_a")) == QList<Binding>{Binding::key(0x20)});
        }
        SteamLayoutLibrary third(nullptr, directory.path());
        QVERIFY(bindingsOf(*third.config(id), 0, Source::ButtonDiamond, QStringLiteral("button_a")) == QList<Binding>{Binding::key(0x20)});
        QVERIFY(bindingsOf(*third.config(id), 2, Source::LeftTrackpad, QStringLiteral("click")) == QList<Binding>{Binding::shortcut(SteamInput::Shortcut::Stats)});
    }

    void reImportingAWorkshopLayoutKeepsItsReBindings()
    {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        SteamLayoutLibrary library(nullptr, directory.path());
        const auto id = library.importText(layoutText, QStringLiteral("2866090215"));
        library.setOverride(id, 0, QStringLiteral("button_diamond"), QStringLiteral("button_a"), QStringLiteral("pad:x"));
        QCOMPARE(library.importText(layoutText, QStringLiteral("2866090215")), id);
        QCOMPARE(library.layouts().size(), 1);
        QVERIFY(bindingsOf(*library.config(id), 0, Source::ButtonDiamond, QStringLiteral("button_a")) == QList<Binding>{Binding::pad(SteamInput::PadButton::X)});
        // A file imported again is a new layout with no re-bindings.
        const auto copy = library.importText(layoutText);
        QVERIFY(copy != id);
        QVERIFY(bindingsOf(*library.config(copy), 0, Source::ButtonDiamond, QStringLiteral("button_a")) == QList<Binding>{Binding::key(0x51)});
    }

    void reBindingsThatAreNotWhatTheLibraryWritesAreDropped()
    {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        QString id;
        QString crowded;
        {
            SteamLayoutLibrary library(nullptr, directory.path());
            id = library.importText(layoutText);
            crowded = library.importText(layoutText);
        }
        QFile index(directory.path() + QStringLiteral("/index.json"));
        QVERIFY(index.open(QIODevice::ReadOnly));
        auto entries = QJsonDocument::fromJson(index.readAll()).array();
        index.close();
        for (int position = 0; position < entries.size(); ++position) {
            auto object = entries.at(position).toObject();
            QJsonObject overrides;
            if (object.value(QStringLiteral("id")).toString() == id) {
                overrides.insert(QStringLiteral("0|button_diamond|button_a"), QStringLiteral("key:87"));
                overrides.insert(QStringLiteral("0|button_diamond|button_b"), QStringLiteral("key:999"));
                overrides.insert(QStringLiteral("0|button_diamond|button_x"), 42);
                overrides.insert(QStringLiteral("0|nowhere|button_a"), QStringLiteral("key:81"));
                overrides.insert(QStringLiteral("00|button_diamond|button_y"), QStringLiteral("key:81"));
                overrides.insert(QStringLiteral("0|button_diamond|../../x"), QStringLiteral("key:81"));
                overrides.insert(QStringLiteral("0|button_diamond"), QStringLiteral("key:81"));
                overrides.insert(QStringLiteral("0|switch|button_back_left"), QStringLiteral("app:stats"));
            } else {
                for (int count = 0; count <= SteamLayoutLibrary::maximumOverrides; ++count)
                    overrides.insert(QStringLiteral("0|button_diamond|input_%1").arg(count), QStringLiteral("key:81"));
            }
            object.insert(QStringLiteral("overrides"), overrides);
            entries.replace(position, object);
        }
        QVERIFY(index.open(QIODevice::WriteOnly | QIODevice::Truncate));
        index.write(QJsonDocument(entries).toJson());
        index.close();

        SteamLayoutLibrary reopened(nullptr, directory.path());
        QCOMPARE(reopened.layouts().size(), 2);
        QStringList kept;
        for (const auto &section : reopened.controls(id)) {
            for (const auto &input : section.toMap().value(QStringLiteral("inputs")).toList()) {
                const auto map = input.toMap();
                if (!map.value(QStringLiteral("override")).toString().isEmpty())
                    kept.append(section.toMap().value(QStringLiteral("source")).toString() + QLatin1Char('|') + map.value(QStringLiteral("input")).toString());
            }
        }
        kept.sort();
        QCOMPARE(kept, (QStringList{QStringLiteral("button_diamond|button_a"), QStringLiteral("switch|button_back_left")}));
        QVERIFY(bindingsOf(*reopened.config(id), 0, Source::ButtonDiamond, QStringLiteral("button_a")) == QList<Binding>{Binding::key(0x57)});
        // Too many to have been written here: all are ignored, the layout is kept as published.
        QVERIFY(reopened.config(crowded).has_value());
        QVERIFY(*reopened.config(crowded) == *SteamInput::Config::fromVdf(layoutText));
    }

    void controlsListEverySetSourceAndInputInOrder()
    {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        SteamLayoutLibrary library(nullptr, directory.path());
        QVERIFY(library.controls(QStringLiteral("missing")).isEmpty());
        const auto id = library.importText(detailedText);
        library.setOverride(id, 0, QStringLiteral("switch"), QStringLiteral("button_capture"), QStringLiteral("app:stats"));
        const auto sections = library.controls(id);

        // Base sets first, then layers; sources in the pad's order; the Steam button never.
        QStringList order;
        for (const auto &value : sections) {
            const auto section = value.toMap();
            order.append(QStringLiteral("%1 %2").arg(section.value(QStringLiteral("set")).toInt()).arg(section.value(QStringLiteral("source")).toString()));
        }
        QCOMPARE(order, (QStringList{
            QStringLiteral("0 button_diamond"), QStringLiteral("0 switch"), QStringLiteral("0 right_trigger"),
            QStringLiteral("0 left_trackpad"), QStringLiteral("0 opennow_system"),
            QStringLiteral("2 left_trackpad"), QStringLiteral("2 opennow_system"),
            QStringLiteral("1 button_diamond")}));

        const auto diamond = sections.at(0).toMap();
        QCOMPARE(diamond.value(QStringLiteral("setTitle")).toString(), QStringLiteral("On Foot"));
        QCOMPARE(diamond.value(QStringLiteral("layer")).toBool(), false);
        QCOMPARE(diamond.value(QStringLiteral("mode")).toString(), QStringLiteral("four_buttons"));
        // Unbound buttons are listed so they can be given a job.
        QCOMPARE(inputNames(diamond), (QStringList{QStringLiteral("button_a"), QStringLiteral("button_b"),
                                                   QStringLiteral("button_x"), QStringLiteral("button_y")}));
        const auto a = inputNamed(diamond, QStringLiteral("button_a"));
        const auto jump = a.value(QStringLiteral("activators")).toList().first().toMap();
        QCOMPARE(jump.value(QStringLiteral("kind")).toString(), QStringLiteral("full"));
        QCOMPARE(jump.value(QStringLiteral("label")).toString(), QStringLiteral("Jump"));
        QCOMPARE(firstBinding(a).value(QStringLiteral("kind")).toString(), QStringLiteral("key"));
        QCOMPARE(firstBinding(a).value(QStringLiteral("text")).toString(), QStringLiteral("Space"));
        QCOMPARE(firstBinding(a).value(QStringLiteral("token")).toString(), QStringLiteral("key:32"));
        QVERIFY(inputNamed(diamond, QStringLiteral("button_b")).value(QStringLiteral("activators")).toList().isEmpty());
        const auto x = inputNamed(diamond, QStringLiteral("button_x")).value(QStringLiteral("activators")).toList();
        QCOMPARE(x.size(), 2);
        QCOMPARE(x.at(1).toMap().value(QStringLiteral("kind")).toString(), QStringLiteral("long"));

        const auto switches = sections.at(1).toMap();
        QCOMPARE(inputNames(switches), (QStringList{
            QStringLiteral("left_bumper"), QStringLiteral("right_bumper"), QStringLiteral("button_menu"),
            QStringLiteral("button_escape"), QStringLiteral("button_capture"), QStringLiteral("button_back_left_upper"),
            QStringLiteral("button_back_left"), QStringLiteral("button_back_right_upper"), QStringLiteral("button_back_right")}));
        const auto layer = firstBinding(inputNamed(switches, QStringLiteral("left_bumper")));
        QCOMPARE(layer.value(QStringLiteral("kind")).toString(), QStringLiteral("holdLayer"));
        QCOMPARE(layer.value(QStringLiteral("target")).toString(), QStringLiteral("Bumper Layer"));
        const auto toggle = inputNamed(switches, QStringLiteral("right_bumper")).value(QStringLiteral("activators")).toList().first().toMap();
        QVERIFY(toggle.value(QStringLiteral("toggle")).toBool());
        QVERIFY(!toggle.value(QStringLiteral("turbo")).toBool());
        const auto change = firstBinding(inputNamed(switches, QStringLiteral("button_escape")));
        QCOMPARE(change.value(QStringLiteral("kind")).toString(), QStringLiteral("changeSet"));
        QCOMPARE(change.value(QStringLiteral("target")).toString(), QStringLiteral("Flying"));
        const auto shift = firstBinding(inputNamed(switches, QStringLiteral("button_back_right_upper")));
        QCOMPARE(shift.value(QStringLiteral("kind")).toString(), QStringLiteral("modeShift"));
        QCOMPARE(shift.value(QStringLiteral("source")).toString(), QStringLiteral("left_trackpad"));
        QCOMPARE(shift.value(QStringLiteral("mode")).toString(), QStringLiteral("radial_menu"));
        QCOMPARE(inputNamed(switches, QStringLiteral("button_capture")).value(QStringLiteral("override")).toString(),
                 QStringLiteral("app:stats"));
        QVERIFY(inputNamed(switches, QStringLiteral("left_bumper")).value(QStringLiteral("override")).toString().isEmpty());

        const auto trigger = sections.at(2).toMap();
        QCOMPARE(inputNames(trigger), (QStringList{QStringLiteral("edge"), QStringLiteral("click")}));
        QCOMPARE(firstBinding(inputNamed(trigger, QStringLiteral("click"))).value(QStringLiteral("token")).toString(),
                 QStringLiteral("mouse:right"));
        QCOMPARE(inputNames(sections.at(3).toMap()), (QStringList{QStringLiteral("click"), QStringLiteral("touch"),
                                                                  QStringLiteral("scroll_clockwise")}));
        QCOMPARE(firstBinding(inputNamed(sections.at(3).toMap(), QStringLiteral("scroll_clockwise"))).value(QStringLiteral("token")).toString(),
                 QStringLiteral("wheel:down"));
        QCOMPARE(inputNames(sections.at(4).toMap()), (QStringList{QStringLiteral("left_grip"), QStringLiteral("right_grip")}));

        const auto menu = sections.at(5).toMap();
        QCOMPARE(menu.value(QStringLiteral("mode")).toString(), QStringLiteral("touch_menu"));
        QCOMPARE(menu.value(QStringLiteral("groupName")).toString(), QStringLiteral("Wheel"));
        QCOMPARE(inputNames(menu), (QStringList{QStringLiteral("click"), QStringLiteral("touch"), QStringLiteral("touch_menu_button_0"),
                                                QStringLiteral("touch_menu_button_2"), QStringLiteral("touch_menu_button_10")}));
        const auto bumperLayer = sections.at(7).toMap();
        QCOMPARE(bumperLayer.value(QStringLiteral("layer")).toBool(), true);
        QCOMPARE(bumperLayer.value(QStringLiteral("setTitle")).toString(), QStringLiteral("Bumper Layer"));
    }

    void controlsLeaveOutInputNamesThePadNeverReports()
    {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        SteamLayoutLibrary library(nullptr, directory.path());
        const auto markup = QStringLiteral("<img src=example.invalid/x.png>");
        const auto id = library.importText(oddNamesText);
        QVERIFY(!id.isEmpty());
        // The parser keeps the key; the rows never show it.
        const auto layout = library.config(id);
        QVERIFY(layout.has_value());
        QVERIFY(layout->groups.at(layout->sets.at(0).groups.at(Source::ButtonDiamond)).inputs.contains(markup));
        const auto sections = library.controls(id);
        QCOMPARE(sections.size(), 2);
        QCOMPARE(inputNames(sections.at(0).toMap()), (QStringList{QStringLiteral("button_a"), QStringLiteral("button_b"),
                                                                  QStringLiteral("button_x"), QStringLiteral("button_y")}));
        QSignalSpy changed(&library, &SteamLayoutLibrary::overridesChanged);
        library.setOverride(id, 0, QStringLiteral("button_diamond"), markup, QStringLiteral("app:stats"));
        QCOMPARE(changed.size(), 0);
    }

    void anIndexNamingAFileOutsideTheLibraryIsIgnored()
    {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        QFile index(directory.path() + QStringLiteral("/index.json"));
        QVERIFY(index.open(QIODevice::WriteOnly));
        index.write(R"([{"id":"../../outside","title":"Escapes"},{"id":"7b1f0c9e-3f5d-4a52-9f0c-0d6a4f6a1c11","title":"Gone"}])");
        index.close();
        QVERIFY(SteamLayoutLibrary(nullptr, directory.path()).layouts().isEmpty());
    }

    void aSteamLayoutIsFetchedByItsDetailsThenItsFile()
    {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        FakeWorkshop workshop;
        FixtureNetwork network(workshop.handler());
        SteamLayoutLibrary library(nullptr, directory.path(), &network);
        QSignalSpy importing(&library, &SteamLayoutLibrary::importingChanged);
        QSignalSpy imported(&library, &SteamLayoutLibrary::layoutImported);
        library.importFromSteam(QStringLiteral("https://steamcommunity.com/sharedfiles/filedetails/?id=2866090215"));
        QVERIFY(library.importing());
        // A second import while one runs asks for nothing.
        library.importFromSteam(QStringLiteral("2866090216"));
        QTRY_COMPARE(imported.size(), 1);
        QVERIFY(!library.importing());
        QCOMPARE(importing.size(), 2);
        const auto &requests = network.requests();
        QCOMPARE(requests.size(), 2);
        QCOMPARE(requests.at(0).operation, QNetworkAccessManager::PostOperation);
        QCOMPARE(requests.at(0).url.host(), QStringLiteral("api.steampowered.com"));
        QCOMPARE(requests.at(0).body, QByteArrayLiteral("itemcount=1&publishedfileids[0]=2866090215"));
        QCOMPARE(requests.at(1).operation, QNetworkAccessManager::GetOperation);
        QCOMPARE(requests.at(1).url, QUrl(workshop.fileUrl));
        for (const auto &request : requests) QCOMPARE(request.transferTimeout, 20'000);
        const auto layouts = library.layouts();
        QCOMPARE(layouts.size(), 1);
        const auto entry = layouts.first().toMap();
        QCOMPARE(entry.value(QStringLiteral("workshopId")).toString(), QStringLiteral("2866090215"));
        QCOMPARE(entry.value(QStringLiteral("title")).toString(), QStringLiteral("Library Layout"));
        QCOMPARE(imported.first().first().toString(), entry.value(QStringLiteral("id")).toString());
        QVERIFY(library.message().startsWith(QStringLiteral("Imported Library Layout.")));

        // Importing it again replaces the copy instead of adding one.
        library.importFromSteam(QStringLiteral("2866090215"));
        QTRY_COMPARE(imported.size(), 2);
        QCOMPARE(library.layouts().size(), 1);
        QCOMPARE(imported.last().first().toString(), entry.value(QStringLiteral("id")).toString());
    }

    void onlySteamsOwnLayoutDownloadsAreFetched_data()
    {
        QTest::addColumn<int>("result");
        QTest::addColumn<int>("app");
        QTest::addColumn<QString>("fileUrl");
        QTest::addColumn<QString>("message");
        const auto missing = QStringLiteral("Steam has no public layout with that ID.");
        QTest::newRow("not published") << 9 << 241100 << QStringLiteral("https://cloud-3.steamusercontent.com/ugc/1") << missing;
        QTest::newRow("another host") << 1 << 241100 << QStringLiteral("https://example.com/ugc/steamusercontent.com") << missing;
        QTest::newRow("plain http") << 1 << 241100 << QStringLiteral("http://cloud-3.steamusercontent.com/ugc/1") << missing;
        QTest::newRow("look-alike host") << 1 << 241100 << QStringLiteral("https://steamusercontent.com.example.com/ugc/1") << missing;
        QTest::newRow("another app's file") << 1 << 620 << QStringLiteral("https://cloud-3.steamusercontent.com/ugc/1")
                                            << QStringLiteral("That file is not a Steam Input layout.");
    }

    void onlySteamsOwnLayoutDownloadsAreFetched()
    {
        QFETCH(int, result);
        QFETCH(int, app);
        QFETCH(QString, fileUrl);
        QFETCH(QString, message);
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        FakeWorkshop workshop;
        workshop.result = result;
        workshop.app = app;
        workshop.fileUrl = fileUrl;
        FixtureNetwork network(workshop.handler());
        SteamLayoutLibrary library(nullptr, directory.path(), &network);
        library.importFromSteam(QStringLiteral("2866090215"));
        QTRY_VERIFY(!library.importing());
        QCOMPARE(library.message(), message);
        QCOMPARE(network.requests().size(), 1);
        QVERIFY(library.layouts().isEmpty());
    }

    void failedOrOversizedDownloadsImportNothing()
    {
        QTemporaryDir directory;
        QVERIFY(directory.isValid());
        FakeWorkshop workshop;
        workshop.detailsDown = true;
        FixtureNetwork network(workshop.handler());
        SteamLayoutLibrary library(nullptr, directory.path(), &network);
        library.importFromSteam(QStringLiteral("2866090215"));
        QTRY_VERIFY(!library.importing());
        QVERIFY(library.message().startsWith(QStringLiteral("Steam could not be reached: ")));
        QCOMPARE(network.requests().size(), 1);

        // A file larger than any layout is dropped as it arrives.
        workshop.detailsDown = false;
        workshop.file = QByteArray(SteamLayoutLibrary::maximumFileBytes + 1, ' ');
        library.importFromSteam(QStringLiteral("2866090215"));
        QTRY_VERIFY(!library.importing());
        QCOMPARE(network.requests().size(), 3);
        QVERIFY(library.message().startsWith(QStringLiteral("Steam could not be reached: ")));
        QVERIFY(library.layouts().isEmpty());

        // A reference without an ID asks for nothing.
        library.importFromSteam(QStringLiteral("no numbers here"));
        QVERIFY(!library.importing());
        QCOMPARE(library.message(), QStringLiteral("That does not contain a Steam layout link or ID."));
        QCOMPARE(network.requests().size(), 3);
    }
};

QTEST_GUILESS_MAIN(SteamLayoutLibraryTest)
#include "tst_steamlayoutlibrary.moc"
