import Foundation
import Testing
@testable import SpoonjoyCore

/// What a household's page shows, asks for and says, without a server.
@Suite("Household page")
struct HouseholdPageTests {
    private static func home(
        name: String = "Home", version: String = "v1", role: String = "owner",
        people: [(name: String, role: String)] = [("jules", "member")],
        lists: [(id: String, items: String)] = [("list_1", "[]")]
    ) throws -> Household {
        let members = ([("ari", role)] + people).map {
            #"{"userId":"chef_\#($0.0)","version":"m1","username":"\#($0.0)","photoUrl":null,"role":"\#($0.1)"}"#
        }
        let lists = lists.map { #"{"id":"\#($0.id)","version":"l1","name":"Groceries","canDelete":true,"items":\#($0.items)}"# }
        return try JSONDecoder().decode(Household.self, from: Data(#"""
        {"id":"home","version":"\#(version)","name":"\#(name)","myRole":"\#(role)","members":[\#(members.joined(separator: ","))],
         "invites":[{"id":"i1","role":"viewer","email":null,"expiresAt":"2027-01-09T12:00:00.000Z"}],"lists":[\#(lists.joined(separator: ","))]}
        """#.utf8))
    }

    private static func error(_ status: Int?, _ code: String = "no", kind: APITransportErrorKind = .apiError) -> APITransportError {
        APITransportError(
            kind: kind, requestID: nil, statusCode: status,
            apiError: status.map { APIError(requestID: "req", code: code, message: "No.", status: $0) }, retryDecision: .doNotRetry
        )
    }

    private static func failure(_ change: HouseholdChange, _ error: any Error, isLeaving: Bool = false, in household: Household?) -> HouseholdChangeFailure {
        HouseholdChangeFailure(change, error, in: household, isLeaving: isLeaving)
    }

    // MARK: What shows

    @Test("the page loads, says it couldn't, shows the household, and says when the cook is no longer in it")
    func page() throws {
        let home = try Self.home()
        let households = Households(all: [home], version: "1")
        var form = HouseholdForm()
        func page(_ households: Households?, _ reading: HouseholdReading) -> HouseholdPage {
            HouseholdPage(id: "home", households: households, reading: reading, form: form)
        }
        #expect(page(nil, .answered) == .loading)
        #expect(page(nil, .failed) == .couldNotRead)
        #expect(page(nil, .unsupported) == .couldNotRead)
        #expect(page(households, .failed) == .open(home), "a copy read before still shows")
        #expect(page(Households(all: [], version: "2"), .answered) == .gone)

        form.question = .leave
        _ = form.begin(.removeMember(householdID: "home", userID: "chef_ari"), by: "chef_ari")
        #expect(page(Households(all: [], version: "2"), .answered) == .leaving)
    }

    @Test("Kitchen says nothing until households are read, or for a server that has none, and says when they couldn't be")
    func cookTogether() throws {
        let home = try Self.home()
        #expect(CookTogether(households: nil, reading: .answered) == .hidden)
        #expect(CookTogether(households: nil, reading: .unsupported) == .hidden)
        #expect(CookTogether(households: nil, reading: .failed) == .couldNotRead)
        #expect(CookTogether(households: Households(all: [home], version: "1"), reading: .failed) == .households([home]))
    }

    @Test("a read that was cut short says nothing about the connection")
    func reading() {
        var reading = HouseholdReading.answered
        reading.record(URLError(.cancelled), isCancelled: true)
        #expect(reading == .answered)
        reading.record(Self.error(503))
        #expect(reading == .failed)
        reading.record(Self.error(404))
        #expect(reading == .unsupported)
        reading.record(nil)
        #expect(reading == .answered)
    }

    @Test("leaving takes the household with the last person, and an only owner has to make another first")
    func leaving() throws {
        #expect(try Self.home(people: []).leaving == .alone)
        #expect(try Self.home(role: "member", people: [("jules", "owner")]).leaving == .withOthersIn)
        #expect(try Self.home(people: [("jules", "owner")]).leaving == .withOthersIn)
        #expect(try Self.home().leaving == .needsAnotherOwner)
        #expect(try Self.home(people: []).peopleCount == "Just you")
        #expect(try Self.home().peopleCount == "2 people")
    }

    @Test("a list says how much is left to buy", arguments: [
        ("[]", "Nothing on it yet"),
        (#"[{"id":"a","text":"milk","checked":true,"addedBy":"ari"}]"#, "Everything is checked off"),
        (#"[{"id":"a","text":"milk","checked":true,"addedBy":"ari"},{"id":"b","text":"eggs","checked":false,"addedBy":"ari"}]"#, "1 to buy")
    ])
    func listSummary(items: String, summary: String) throws {
        #expect(try Self.home(lists: [("list_1", items)]).lists[0].summary == summary)
    }

    @Test("an invite says when it ends, and every role says what it lets someone do")
    func inviteAndRoles() throws {
        #expect(try Self.home().invites[0].expiry == Date(timeIntervalSince1970: 1_799_496_000))
        #expect(HouseholdRole.everyRole.map(\.title) == ["Owner", "Member", "View-only"])
        #expect(Set(HouseholdRole.everyRole.map(\.meaning)).count == 3)
        #expect(!HouseholdRole.invitable.contains(.owner), "an owner is made of someone who is in already")
    }

    // MARK: What is typed

    @Test("a name is trimmed, stops at what the server takes, and spaces alone are no name")
    func names() throws {
        let home = try Self.home()
        var form = HouseholdForm()
        #expect(form.start == nil)
        form.startName = "  The Lees "
        #expect(form.start == .start(name: "The Lees"))
        form.listName = "   "
        #expect(form.addList(to: home) == nil)
        form.listName = String(repeating: "👩‍🍳", count: 30)
        #expect(form.listName.utf16.count <= 80 && form.listName.allSatisfy { $0 == "👩‍🍳" }, "no character is cut in half")

        #expect(form.name(of: home) == "Home")
        form.type(name: "Home", for: home)
        #expect(form.rename(home) == nil, "focusing the field changes nothing")
        form.type(name: "Ours", for: home)
        #expect(form.name(of: home) == "Ours")
        #expect(form.rename(home) == .rename(householdID: "home", name: "Ours", baseVersion: "v1"))
    }

    @Test("a name typed over one that was changed meanwhile is refused once, then replaces it on purpose")
    func renameConflict() throws {
        var form = HouseholdForm()
        form.type(name: "Ours", for: try Self.home())
        let theirs = try Self.home(name: "Theirs", version: "v2")
        let first = try #require(form.rename(theirs))
        #expect(first == .rename(householdID: "home", name: "Ours", baseVersion: "v1"))
        let id = form.begin(first)
        form.fail(first, Self.error(409, "edit_conflict"), in: theirs)
        #expect(form.failure(at: .name, in: theirs)?.title == "Someone else renamed it first")

        let second = try #require(form.rename(theirs))
        #expect(second == .rename(householdID: "home", name: "Ours", baseVersion: "v2"))
        #expect(form.begin(second) != id, "saving over theirs is another change")
        form.finish(second)
        #expect(form.name(of: theirs) == "Theirs", "what was typed is gone")
    }

    // MARK: Sending

    @Test("trying the same thing again sends the same change; anything else, and the next one like it, is another")
    func sameChangeAgain() throws {
        let home = try Self.home()
        var form = HouseholdForm()
        form.listName = "Costco"
        let add = try #require(form.addList(to: home))
        let id = form.begin(add)
        form.fail(add, Self.error(nil, kind: .offline), in: home)
        #expect(form.listName == "Costco", "what was typed stays")
        #expect(form.begin(.addList(householdID: "home", name: "Farm")) != id)
        #expect(form.begin(add) == id)
        #expect(form.failure == nil)
        form.finish(add)
        #expect(form.listName.isEmpty)
        #expect(form.begin(add) != id, "a second list of that name is meant")
    }

    @Test("what is typed while a change is on its way is still there when it is done")
    func typingWhileSending() throws {
        let home = try Self.home()
        var form = HouseholdForm()
        form.listName = "Costco"
        let add = try #require(form.addList(to: home))
        _ = form.begin(add)
        form.listName = "Farm"
        form.finish(add)
        #expect(form.listName == "Farm")

        form.type(name: "Ours", for: home)
        let rename = try #require(form.rename(home))
        _ = form.begin(rename)
        form.type(name: "Ours too", for: home)
        form.finish(rename)
        #expect(form.rename(try Self.home(name: "Ours", version: "v2")) == .rename(householdID: "home", name: "Ours too", baseVersion: "v2"))
    }

    @Test("each finished change closes what it was made in")
    func finishing() {
        var form = HouseholdForm()
        (form.isStarting, form.startName, form.openPerson) = (true, "Home", "chef_jules")
        form.finish(.start(name: "Home"))
        #expect(!form.isStarting && form.startName.isEmpty && form.openPerson == "chef_jules")
        form.question = .removeMember(userID: "chef_jules")
        let remove = HouseholdChange.removeMember(householdID: "home", userID: "chef_jules")
        _ = form.begin(remove, by: "chef_ari")
        #expect(form.question == nil && !form.isLeaving)
        form.finish(remove)
        #expect(form.openPerson == nil)
        form.finish(.deleteList(householdID: "home", listID: "list_1", baseVersion: "l1"))
    }

    @Test("an invite's link shows until it is put away, and one that came without its link is made anew")
    func inviteLink() throws {
        let home = try Self.home()
        let invite = HouseholdChange.invite(householdID: "home", role: .viewer)
        let url = try #require(URL(string: "https://spoonjoy.app/join/x"))
        var form = HouseholdForm()
        let id = form.begin(invite)
        form.fail(invite, HouseholdChangeError.noInviteLink, in: home)
        #expect(form.begin(invite) != id)
        form.finishInvite(as: .viewer, to: home, link: url)
        #expect(form.link == .init(url: url, role: .viewer))
        form.dismissLink()
        #expect(form.link == nil)
    }

    @Test("an invite made while the page asks about leaving shows its link, and leaves nothing")
    func inviteWhileAskedAboutLeaving() throws {
        let home = try Self.home()
        let households = Households(all: [home], version: "1")
        let url = try #require(URL(string: "https://spoonjoy.app/join/x"))
        var form = HouseholdForm()
        form.question = .leave
        _ = form.begin(.invite(householdID: "home", role: .member), by: "chef_ari")
        form.finishInvite(as: .member, to: home, link: url)
        #expect(!form.isLeaving)
        #expect(form.link?.url == url)
        #expect(HouseholdPage(id: "home", households: households, reading: .answered, form: form) == .open(home))
    }

    @Test("a list added while the page asks about leaving keeps the page open")
    func addListWhileAskedAboutLeaving() throws {
        let home = try Self.home()
        let households = Households(all: [home], version: "1")
        var form = HouseholdForm()
        form.listName = "Costco"
        form.question = .leave
        let add = try #require(form.addList(to: home))
        _ = form.begin(add, by: "chef_ari")
        form.finish(add)
        #expect(!form.isLeaving)
        #expect(HouseholdPage(id: "home", households: households, reading: .answered, form: form) == .open(home))
    }

    @Test("leaving that didn't go through puts the page back and says so")
    func leavingFails() throws {
        let home = try Self.home(role: "member", people: [("jules", "owner")])
        let leave = HouseholdChange.removeMember(householdID: "home", userID: "chef_ari")
        var form = HouseholdForm()
        form.question = .leave
        _ = form.begin(leave, by: "chef_ari")
        #expect(form.isLeaving)
        form.fail(leave, Self.error(nil, kind: .offline), in: home)
        #expect(!form.isLeaving)
        #expect(form.failure(at: .leave, in: home)?.title == "Couldn’t leave Home")
    }

    // MARK: What is said

    @Test("a failure says what didn't happen, where it was asked for")
    func failureWords() throws {
        let home = try Self.home()
        let error = Self.error(503)
        let join = try #require(URL(string: "https://spoonjoy.app/join/x"))
        let cases: [(HouseholdChange, HouseholdChangeFailure.Place, String)] = [
            (.start(name: "Ours"), .start, "Couldn’t start Ours"),
            (.join(inviteURL: join), .start, "Couldn’t join that household"),
            (.rename(householdID: "home", name: "Ours", baseVersion: "v1"), .name, "Couldn’t rename it to Ours"),
            (.setRole(householdID: "home", userID: "chef_jules", role: .owner, baseVersion: "m1"), .person(id: "chef_jules"), "Couldn’t make jules an owner"),
            (.setRole(householdID: "home", userID: "chef_jules", role: .member, baseVersion: "m1"), .person(id: "chef_jules"), "Couldn’t make jules a member"),
            (.setRole(householdID: "home", userID: "chef_x", role: .viewer, baseVersion: "m1"), .person(id: "chef_x"), "Couldn’t make them view-only"),
            (.removeMember(householdID: "home", userID: "chef_jules"), .person(id: "chef_jules"), "Couldn’t remove jules"),
            (.removeMember(householdID: "home", userID: "chef_x"), .person(id: "chef_x"), "Couldn’t remove them"),
            (.invite(householdID: "home", role: .member), .invite, "Couldn’t make an invite link"),
            (.turnOffInvite(householdID: "home", inviteID: "i1"), .invite, "Couldn’t turn off that invite"),
            (.addList(householdID: "home", name: "Costco"), .lists, "Couldn’t add Costco"),
            (.deleteList(householdID: "home", listID: "list_1", baseVersion: "l1"), .list(id: "list_1"), "Couldn’t delete Groceries"),
            (.deleteList(householdID: "home", listID: "list_x", baseVersion: "l1"), .list(id: "list_x"), "Couldn’t delete the list")
        ]
        for (change, place, title) in cases {
            let failure = Self.failure(change, error, in: home)
            #expect(failure.place == place && failure.title == title)
            #expect(failure.message == "Try again in a moment.")
        }
        let leave = HouseholdChange.removeMember(householdID: "home", userID: "chef_ari")
        #expect(Self.failure(leave, error, isLeaving: true, in: nil).title == "Couldn’t leave the household")
    }

    @Test("a failure says why, when the app knows")
    func failureReasons() throws {
        let home = try Self.home()
        let add = HouseholdChange.addList(householdID: "home", name: "Costco")
        #expect(Self.failure(add, Self.error(nil, kind: .offline), in: home).message.contains("needs a connection"))
        #expect(Self.failure(add, Self.error(403), in: home).message.contains("has changed"))
        #expect(Self.failure(add, Self.error(404), in: home).message.contains("no longer there"))
        #expect(Self.failure(add, HouseholdChangeError.notSignedIn, in: home).message == "Sign in again to change a household.")
        #expect(Self.failure(add, URLError(.badURL), in: home).message == "Try again in a moment.")

        let conflict = Self.error(409, "edit_conflict")
        #expect(Self.failure(.deleteList(householdID: "home", listID: "list_1", baseVersion: "l1"), conflict, in: home).title == "Someone changed Groceries, so it wasn’t deleted")
        #expect(Self.failure(.setRole(householdID: "home", userID: "chef_jules", role: .owner, baseVersion: "m1"), conflict, in: home).title == "Someone else changed what jules can do first")
        #expect(Self.failure(add, conflict, in: home).title == "Couldn’t add Costco")
    }

    @Test("what a failure was about may be gone, so its section says it")
    func failurePlaces() throws {
        let home = try Self.home()
        let asMember = try Self.home(role: "member", people: [("jules", "owner")])
        func failed(_ change: HouseholdChange, _ error: APITransportError = Self.error(503)) -> HouseholdForm {
            var form = HouseholdForm()
            form.type(name: "Ours", for: home)
            form.fail(change, error, in: home)
            return form
        }
        #expect(HouseholdForm().failure(at: .lists, in: home) == nil)

        let list = failed(.deleteList(householdID: "home", listID: "list_1", baseVersion: "l1"))
        #expect(list.failure(at: .list(id: "list_1"), in: home) != nil)
        #expect(list.failure(at: .lists, in: home) == nil)
        #expect(list.failure(at: .lists, in: try Self.home(lists: [])) != nil)

        let person = failed(.removeMember(householdID: "home", userID: "chef_jules"))
        #expect(person.failure(at: .person(id: "chef_jules"), in: home) != nil)
        #expect(person.failure(at: .people, in: try Self.home(people: [])) != nil)

        let invite = failed(.invite(householdID: "home", role: .member))
        #expect(invite.failure(at: .invite, in: home) != nil)
        #expect(invite.failure(at: .people, in: asMember) != nil, "a member has no Invite section")

        let name = failed(.rename(householdID: "home", name: "Ours", baseVersion: "v1"))
        #expect(name.failure(at: .name, in: home) != nil)
        #expect(name.failure(at: .name, in: try Self.home(name: "Ours")) == nil, "it was renamed, though the answer was lost")
        #expect(name.failure(at: .name, in: asMember) == nil)
    }
}
