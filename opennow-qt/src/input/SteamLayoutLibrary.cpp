#include "input/SteamLayoutLibrary.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUuid>

#include <algorithm>
#include <limits>
#include <vector>

namespace {
using SteamInput::Config;
using Source = Config::Source;

constexpr int steamLayoutsApp = 241100;
constexpr int requestTimeoutMs = 20'000;
constexpr int maximumTitleChars = 120;
constexpr int maximumInputChars = 64;
// The Steam button always opens the stream menu on desktop, so it cannot be re-bound here.
const auto steamInput = QStringLiteral("steam");

// Input names as layouts spell them, such as "button_a" or "touch_menu_button_3".
bool validInputName(const QString &input)
{
    if (input.isEmpty() || input.size() > maximumInputChars) return false;
    return std::all_of(input.cbegin(), input.cend(), [](QChar character) {
        return (character >= u'a' && character <= u'z') || (character >= u'A' && character <= u'Z')
            || (character >= u'0' && character <= u'9') || character == u'_';
    });
}

// Only keys exactly as Config::overrideKey writes them.
bool validOverrideKey(const QString &key)
{
    const auto parts = key.split(QLatin1Char('|'));
    if (parts.size() != 3) return false;
    const auto set = SteamInput::parseInteger(parts[0]);
    const auto source = SteamInput::sourceFromToken(parts[1]);
    if (!set || *set < 0 || *set > std::numeric_limits<int>::max() || !source || !validInputName(parts[2])) return false;
    return Config::overrideKey(static_cast<int>(*set), *source, parts[2]) == key;
}

// The pad's own inputs on a source, in the order the pad lists its controls, so one the layout
// leaves unused can be given a job. The triggers are their outer ring and full pull.
QStringList padInputs(Source source)
{
    switch (source) {
    case Source::ButtonDiamond:
        return {QStringLiteral("button_a"), QStringLiteral("button_b"), QStringLiteral("button_x"), QStringLiteral("button_y")};
    case Source::Switches:
        return {QStringLiteral("left_bumper"), QStringLiteral("right_bumper"), QStringLiteral("button_menu"),
                QStringLiteral("button_escape"), QStringLiteral("button_capture"), QStringLiteral("button_back_left_upper"),
                QStringLiteral("button_back_left"), QStringLiteral("button_back_right_upper"), QStringLiteral("button_back_right")};
    case Source::Dpad:
        return {QStringLiteral("dpad_north"), QStringLiteral("dpad_south"), QStringLiteral("dpad_west"), QStringLiteral("dpad_east")};
    case Source::Joystick:
    case Source::RightJoystick:
    case Source::LeftTrackpad:
    case Source::RightTrackpad:
        return {QStringLiteral("click"), QStringLiteral("touch")};
    case Source::LeftTrigger:
    case Source::RightTrigger:
        return {QStringLiteral("edge"), QStringLiteral("click")};
    case Source::Gyro:
        return {};
    case Source::System:
        return {QStringLiteral("left_grip"), QStringLiteral("right_grip")};
    }
    return {};
}

// Names compared as a person reads them: without regard to case, and runs of digits by value.
bool naturalLess(const QString &left, const QString &right)
{
    qsizetype i = 0;
    qsizetype j = 0;
    while (i < left.size() && j < right.size()) {
        if (left[i].isDigit() && right[j].isDigit()) {
            auto endLeft = i;
            while (endLeft < left.size() && left[endLeft].isDigit()) ++endLeft;
            auto endRight = j;
            while (endRight < right.size() && right[endRight].isDigit()) ++endRight;
            auto a = QStringView(left).sliced(i, endLeft - i);
            auto b = QStringView(right).sliced(j, endRight - j);
            while (a.size() > 1 && a.front() == u'0') a = a.sliced(1);
            while (b.size() > 1 && b.front() == u'0') b = b.sliced(1);
            if (a.size() != b.size()) return a.size() < b.size();
            if (const auto order = a.compare(b); order != 0) return order < 0;
            i = endLeft;
            j = endRight;
            continue;
        }
        const auto a = left[i].toLower();
        const auto b = right[j].toLower();
        if (a != b) return a < b;
        ++i;
        ++j;
    }
    if (left.size() - i != right.size() - j) return left.size() - i < right.size() - j;
    return left < right;
}

QString activatorKind(Config::Activator::Kind kind)
{
    using Kind = Config::Activator::Kind;
    switch (kind) {
    case Kind::FullPress: return QStringLiteral("full");
    case Kind::SoftPress: return QStringLiteral("soft");
    case Kind::LongPress: return QStringLiteral("long");
    case Kind::DoublePress: return QStringLiteral("double");
    case Kind::StartPress: return QStringLiteral("start");
    case Kind::Release: return QStringLiteral("release");
    }
    return {};
}

QVariantMap bindingData(const Config &layout, const Config::Binding &binding)
{
    using Kind = Config::Binding::Kind;
    using SteamInput::Action;
    QVariantMap data{{QStringLiteral("text"), binding.shortTitle()}};
    const auto setTitle = [&] {
        const auto set = layout.sets.find(binding.value);
        return set == layout.sets.end() ? QString() : set->second.title;
    };
    QString kind;
    std::optional<Action> action;
    switch (binding.kind) {
    case Kind::Key:
        kind = QStringLiteral("key");
        if (binding.value >= 1 && binding.value <= 254) action = Action::key(binding.value);
        break;
    case Kind::MouseButton:
        kind = QStringLiteral("mouse");
        if (binding.value >= 1 && binding.value <= 3) action = Action::mouse(binding.value);
        break;
    case Kind::Wheel:
        kind = QStringLiteral("wheel");
        action = Action::wheel(binding.value);
        break;
    case Kind::Pad:
        kind = QStringLiteral("pad");
        action = Action::pad(binding.padButton());
        break;
    case Kind::Shortcut:
        kind = QStringLiteral("shortcut");
        action = Action::shortcut(binding.shortcutAction());
        break;
    case Kind::ChangeSet: kind = QStringLiteral("changeSet"); data.insert(QStringLiteral("target"), setTitle()); break;
    case Kind::HoldLayer: kind = QStringLiteral("holdLayer"); data.insert(QStringLiteral("target"), setTitle()); break;
    case Kind::AddLayer: kind = QStringLiteral("addLayer"); data.insert(QStringLiteral("target"), setTitle()); break;
    case Kind::RemoveLayer: kind = QStringLiteral("removeLayer"); data.insert(QStringLiteral("target"), setTitle()); break;
    case Kind::ModeShift: {
        kind = QStringLiteral("modeShift");
        const auto group = layout.groups.find(binding.value);
        data.insert(QStringLiteral("source"), SteamInput::sourceToken(binding.source));
        data.insert(QStringLiteral("mode"), SteamInput::modeToken(group == layout.groups.end() ? Config::Mode::Disabled
                                                                                               : group->second.mode));
        break;
    }
    }
    data.insert(QStringLiteral("kind"), kind);
    data.insert(QStringLiteral("token"), action ? action->token() : QString());
    return data;
}

QString readText(const QString &path)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly) || file.size() > SteamLayoutLibrary::maximumFileBytes) return {};
    return QString::fromUtf8(file.readAll());
}

bool writeAtomically(const QString &path, const QByteArray &bytes)
{
    QSaveFile file(path);
    return file.open(QIODevice::WriteOnly) && file.write(bytes) == bytes.size() && file.commit();
}
}

SteamLayoutLibrary::SteamLayoutLibrary(QObject *parent, QString directory, QNetworkAccessManager *network)
    : QObject(parent), m_directory(std::move(directory)), m_network(network)
{
    if (m_directory.isEmpty()) {
        m_directory = QStandardPaths::writableLocation(QStandardPaths::AppDataLocation)
            + QStringLiteral("/SteamLayouts");
    }
    QDir().mkpath(m_directory);
    if (!m_network) m_network = new QNetworkAccessManager(this);
    QFile index(m_directory + QStringLiteral("/index.json"));
    if (!index.open(QIODevice::ReadOnly)) return;
    const auto stored = QJsonDocument::fromJson(index.readAll()).array();
    for (const auto &value : stored) {
        const auto object = value.toObject();
        Entry entry;
        entry.id = object.value(QStringLiteral("id")).toString();
        entry.title = object.value(QStringLiteral("title")).toString();
        entry.controllerType = object.value(QStringLiteral("controllerType")).toString();
        entry.workshopId = object.value(QStringLiteral("workshopId")).toString();
        entry.importedAt = QDateTime::fromString(object.value(QStringLiteral("importedAt")).toString(), Qt::ISODate);
        for (const auto &note : object.value(QStringLiteral("notes")).toArray()) entry.notes.append(note.toString());
        // Re-bindings that are not what this class writes are dropped; the layout itself is kept.
        const auto overrides = object.value(QStringLiteral("overrides")).toObject();
        if (overrides.size() <= maximumOverrides) {
            for (auto it = overrides.constBegin(); it != overrides.constEnd(); ++it) {
                const auto action = SteamInput::Action::fromToken(it.value().toString());
                if (action && validOverrideKey(it.key())) entry.overrides.insert(it.key(), action->token());
            }
        }
        // IDs become file names, so only the ones this class makes are accepted.
        if (QUuid::fromString(entry.id).isNull() || !QFileInfo::exists(filePath(entry.id))) continue;
        m_entries.append(entry);
    }
    // What is unsupported depends on this version of the app, not the one that imported the file.
    for (auto &entry : m_entries) {
        if (const auto layout = published(entry.id)) entry.notes = layout->notes;
    }
}

QVariantList SteamLayoutLibrary::layouts() const
{
    QVariantList result;
    for (const auto &entry : m_entries) {
        result.append(QVariantMap{
            {QStringLiteral("id"), entry.id},
            {QStringLiteral("title"), entry.title},
            {QStringLiteral("controllerType"), entry.controllerType},
            {QStringLiteral("workshopId"), entry.workshopId},
            {QStringLiteral("notes"), entry.notes},
        });
    }
    return result;
}

const SteamLayoutLibrary::Entry *SteamLayoutLibrary::entry(const QString &id) const
{
    const auto found = std::find_if(m_entries.cbegin(), m_entries.cend(), [&](const Entry &entry) { return entry.id == id; });
    return found == m_entries.cend() ? nullptr : &*found;
}

std::optional<SteamInput::Config> SteamLayoutLibrary::published(const QString &id) const
{
    if (!entry(id)) return std::nullopt;
    if (const auto cached = m_published.constFind(id); cached != m_published.cend()) return *cached;
    auto config = SteamInput::Config::fromVdf(readText(filePath(id)));
    if (config) m_published.insert(id, *config);
    return config;
}

std::optional<SteamInput::Config> SteamLayoutLibrary::config(const QString &id) const
{
    auto layout = published(id);
    if (const auto *known = entry(id); layout && known && !known->overrides.isEmpty()) layout->applyOverrides(known->overrides);
    return layout;
}

void SteamLayoutLibrary::setOverride(const QString &layoutId, int set, const QString &source, const QString &input,
                                     const QString &token)
{
    const auto found = std::find_if(m_entries.begin(), m_entries.end(), [&](const Entry &entry) { return entry.id == layoutId; });
    const auto parsedSource = SteamInput::sourceFromToken(source);
    if (found == m_entries.end() || !parsedSource || !validInputName(input)
        || (*parsedSource == Source::System && input == steamInput)) {
        return;
    }
    const auto layout = published(layoutId);
    if (!layout || !layout->sets.contains(set)) return;
    const auto key = Config::overrideKey(set, *parsedSource, input);
    if (token.isEmpty()) {
        if (found->overrides.remove(key) == 0) return;
    } else {
        const auto action = SteamInput::Action::fromToken(token);
        if (!action) return;
        const auto value = action->token();
        if (found->overrides.value(key) == value) return;
        if (!found->overrides.contains(key) && found->overrides.size() >= maximumOverrides) return;
        found->overrides.insert(key, value);
    }
    saveIndex();
    emit overridesChanged(layoutId);
}

QVariantList SteamLayoutLibrary::controls(const QString &layoutId) const
{
    const auto *known = entry(layoutId);
    const auto layout = published(layoutId);
    if (!known || !layout) return {};
    std::vector<const Config::ActionSet *> sets;
    for (const auto &[unusedId, set] : layout->sets) sets.push_back(&set);
    std::stable_sort(sets.begin(), sets.end(), [](const Config::ActionSet *left, const Config::ActionSet *right) {
        return std::pair(left->isLayer, left->id) < std::pair(right->isLayer, right->id);
    });
    static constexpr Source sourceOrder[]{Source::ButtonDiamond, Source::Switches, Source::Dpad, Source::LeftTrigger,
                                          Source::RightTrigger, Source::Joystick, Source::RightJoystick,
                                          Source::LeftTrackpad, Source::RightTrackpad, Source::Gyro, Source::System};
    QVariantList sections;
    for (const auto *set : sets) {
        for (const auto source : sourceOrder) {
            const auto assigned = set->groups.find(source);
            if (assigned == set->groups.end()) continue;
            const auto groupFound = layout->groups.find(assigned->second);
            const Config::Group *group = groupFound == layout->groups.end() ? nullptr : &groupFound->second;
            auto names = padInputs(source);
            QStringList bound;
            // A name the pad never reports does nothing and cannot be re-bound, so it is left out;
            // that also keeps an author's markup in an input key away from the rows.
            if (group) {
                for (const auto &[name, unusedActivators] : group->inputs) {
                    if (validInputName(name)) bound.append(name);
                }
            }
            std::sort(bound.begin(), bound.end(), naturalLess);
            for (const auto &name : bound) {
                if (!names.contains(name)) names.append(name);
            }
            if (source == Source::System) names.removeAll(steamInput);
            QVariantList inputs;
            for (const auto &name : names) {
                QVariantList activators;
                if (group) {
                    if (const auto it = group->inputs.find(name); it != group->inputs.end()) {
                        for (const auto &activator : it->second) {
                            QVariantList bindings;
                            for (const auto &binding : activator.bindings) bindings.append(bindingData(*layout, binding));
                            activators.append(QVariantMap{
                                {QStringLiteral("kind"), activatorKind(activator.kind)},
                                {QStringLiteral("toggle"), activator.toggle},
                                {QStringLiteral("turbo"), activator.holdRepeats},
                                {QStringLiteral("label"), activator.label},
                                {QStringLiteral("bindings"), bindings},
                            });
                        }
                    }
                }
                inputs.append(QVariantMap{
                    {QStringLiteral("input"), name},
                    {QStringLiteral("override"), known->overrides.value(Config::overrideKey(set->id, source, name))},
                    {QStringLiteral("activators"), activators},
                });
            }
            sections.append(QVariantMap{
                {QStringLiteral("set"), set->id},
                {QStringLiteral("setTitle"), set->title},
                {QStringLiteral("layer"), set->isLayer},
                {QStringLiteral("source"), SteamInput::sourceToken(source)},
                {QStringLiteral("mode"), SteamInput::modeToken(group ? group->mode : Config::Mode::Disabled)},
                {QStringLiteral("groupName"), group ? group->name : QString()},
                {QStringLiteral("inputs"), inputs},
            });
        }
    }
    return sections;
}

QString SteamLayoutLibrary::workshopId(const QString &text)
{
    QString last;
    QString current;
    const auto close = [&] {
        if (current.size() >= 6) last = current;
        current.clear();
    };
    for (const auto character : text) {
        if (character >= QLatin1Char('0') && character <= QLatin1Char('9')) current.append(character);
        else close();
    }
    close();
    return last.size() <= 20 ? last : QString();
}

QString SteamLayoutLibrary::importText(const QString &vdf, const QString &workshopId, const QString &fallbackTitle)
{
    const auto bytes = vdf.toUtf8();
    if (bytes.size() > maximumFileBytes) {
        setMessage(QStringLiteral("That file is too large to be a layout."));
        return {};
    }
    const auto config = SteamInput::Config::fromVdf(vdf);
    if (!config) {
        setMessage(QStringLiteral("That file is not a Steam Input layout."));
        return {};
    }
    const auto existing = workshopId.isEmpty() ? m_entries.cend()
        : std::find_if(m_entries.cbegin(), m_entries.cend(), [&](const Entry &entry) { return entry.workshopId == workshopId; });
    Entry entry;
    entry.id = existing != m_entries.cend() ? existing->id : QUuid::createUuid().toString(QUuid::WithoutBraces);
    entry.title = config->title.isEmpty() || config->title.startsWith(QLatin1Char('#')) ? fallbackTitle : config->title;
    if (entry.title.isEmpty()) entry.title = QStringLiteral("Steam Layout");
    entry.title.truncate(maximumTitleChars);
    entry.controllerType = config->controllerType;
    entry.workshopId = workshopId;
    entry.importedAt = QDateTime::currentDateTimeUtc();
    entry.notes = config->notes;
    // What the player re-bound is kept when Steam's copy is fetched again.
    if (existing != m_entries.cend()) entry.overrides = existing->overrides;
    if (!writeAtomically(filePath(entry.id), bytes)) {
        setMessage(QStringLiteral("The layout could not be saved."));
        return {};
    }
    m_published.insert(entry.id, *config);
    m_entries.removeIf([&](const Entry &other) { return other.id == entry.id; });
    m_entries.prepend(entry);
    saveIndex();
    setMessage(entry.notes.isEmpty() ? QStringLiteral("Imported %1.").arg(entry.title)
        : QStringLiteral("Imported %1. Not all of it is supported: %2").arg(entry.title, entry.notes.join(QLatin1Char(' '))));
    emit layoutsChanged();
    emit layoutImported(entry.id);
    return entry.id;
}

void SteamLayoutLibrary::importFile(const QUrl &file)
{
    const auto path = file.toLocalFile();
    const QFileInfo info(path);
    if (!info.isFile() || info.size() > maximumFileBytes) {
        setMessage(QStringLiteral("That file is not a Steam Input layout."));
        return;
    }
    importText(readText(path), {}, info.completeBaseName());
}

void SteamLayoutLibrary::remove(const QString &id)
{
    const auto removed = m_entries.removeIf([&](const Entry &entry) { return entry.id == id; });
    if (removed == 0) return;
    m_published.remove(id);
    QFile::remove(filePath(id));
    saveIndex();
    emit layoutsChanged();
}

void SteamLayoutLibrary::importFromSteam(const QString &reference)
{
    const auto id = workshopId(reference);
    if (id.isEmpty()) {
        setMessage(QStringLiteral("That does not contain a Steam layout link or ID."));
        return;
    }
    if (m_importing) return;
    setImporting(true);
    setMessage({});
    QNetworkRequest request(QUrl(QStringLiteral("https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/")));
    request.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/x-www-form-urlencoded"));
    request.setTransferTimeout(requestTimeoutMs);
    auto *reply = m_network->post(request, QStringLiteral("itemcount=1&publishedfileids[0]=%1").arg(id).toUtf8());
    connect(reply, &QNetworkReply::finished, this, [this, reply, id] {
        reply->deleteLater();
        if (reply->error() != QNetworkReply::NoError) {
            setImporting(false);
            setMessage(QStringLiteral("Steam could not be reached: %1").arg(reply->errorString()));
            return;
        }
        const auto details = QJsonDocument::fromJson(reply->readAll()).object()
            .value(QStringLiteral("response")).toObject()
            .value(QStringLiteral("publishedfiledetails")).toArray().first().toObject();
        // Result 1 is success; the link must be Steam's own HTTPS download for a layout file.
        const QUrl file(details.value(QStringLiteral("file_url")).toString());
        if (details.value(QStringLiteral("result")).toInt() != 1 || file.scheme() != QStringLiteral("https")
                || !file.host().endsWith(QStringLiteral("steamusercontent.com"))) {
            setImporting(false);
            setMessage(QStringLiteral("Steam has no public layout with that ID."));
            return;
        }
        if (details.value(QStringLiteral("consumer_app_id")).toInt() != steamLayoutsApp) {
            setImporting(false);
            setMessage(QStringLiteral("That file is not a Steam Input layout."));
            return;
        }
        finishDownload(id, details.value(QStringLiteral("title")).toString(), file);
    });
}

void SteamLayoutLibrary::finishDownload(const QString &id, const QString &title, const QUrl &file)
{
    QNetworkRequest request(file);
    request.setTransferTimeout(requestTimeoutMs);
    auto *reply = m_network->get(request);
    connect(reply, &QNetworkReply::downloadProgress, reply, [reply](qint64 received, qint64) {
        if (received > maximumFileBytes) reply->abort();
    });
    connect(reply, &QNetworkReply::finished, this, [this, reply, id, title] {
        reply->deleteLater();
        setImporting(false);
        if (reply->error() != QNetworkReply::NoError) {
            setMessage(QStringLiteral("Steam could not be reached: %1").arg(reply->errorString()));
            return;
        }
        importText(QString::fromUtf8(reply->readAll()), id, title);
    });
}

QString SteamLayoutLibrary::filePath(const QString &id) const
{
    return m_directory + QLatin1Char('/') + id + QStringLiteral(".vdf");
}

void SteamLayoutLibrary::saveIndex() const
{
    QJsonArray stored;
    for (const auto &entry : m_entries) {
        QJsonObject overrides;
        for (auto it = entry.overrides.cbegin(); it != entry.overrides.cend(); ++it) overrides.insert(it.key(), it.value());
        stored.append(QJsonObject{
            {QStringLiteral("id"), entry.id},
            {QStringLiteral("title"), entry.title},
            {QStringLiteral("controllerType"), entry.controllerType},
            {QStringLiteral("workshopId"), entry.workshopId},
            {QStringLiteral("importedAt"), entry.importedAt.toString(Qt::ISODate)},
            {QStringLiteral("notes"), QJsonArray::fromStringList(entry.notes)},
            {QStringLiteral("overrides"), overrides},
        });
    }
    writeAtomically(m_directory + QStringLiteral("/index.json"), QJsonDocument(stored).toJson(QJsonDocument::Compact));
}

void SteamLayoutLibrary::setMessage(const QString &message)
{
    if (m_message == message) return;
    m_message = message;
    emit messageChanged();
}

void SteamLayoutLibrary::setImporting(bool importing)
{
    if (m_importing == importing) return;
    m_importing = importing;
    emit importingChanged();
}
