import Foundation
import SwiftProtobuf
import Testing

@testable import Parley
@testable import ParleyData
@testable import ParleyDomain

/// Message cards drawn as Google Chat draws them: private messages, a row's end button (a poll's Vote), bold and HTML
/// card text, header pictures, collapsible sections, buttons of every look, pictures that animate and open, and the
/// buttons an app puts under its message. Content-free shapes of what apps send.
struct CardEngineTests {
    private func text(_ string: String, weight: Int32 = 0) -> Dynamite_FormattedText {
        .with {
            $0.segments = [
                .with {
                    $0.run = .with { run in
                        run.text = string
                        run.weight = weight
                    }
                }
            ]
        }
    }
    private static let vote = Wire.encoded(Dynamite_CardAction.with { $0.function = "vote" })
    private func message(
        _ widgets: [Dynamite_CardWidget] = [], body: String = "", configure: (inout Dynamite_Message) -> Void = { _ in }
    ) -> Dynamite_Message {
        .with { built in
            built.id.messageID = "m1"
            built.id.parentID.topicID.topicID = "m1"
            built.textBody = body
            built.creator.userID.id = "bot1"
            if !widgets.isEmpty {
                built.appAttachments = [
                    .with {
                        $0.attachmentID = "c1"
                        $0.card.sections = [.with { $0.widgets = widgets }]
                    }
                ]
            }
            configure(&built)
        }
    }
    private func mapped(_ proto: Dynamite_Message) throws -> ParleyDomain.Message {
        try #require(DynamiteMapper.message(proto, in: "space/s", selfID: "me", people: [:]))
    }
    private func card(_ proto: Dynamite_Message) throws -> Card {
        try #require(try mapped(proto).attachments.first?.card)
    }
    private func gaps(_ proto: Dynamite_Message) -> [String] { MessageCoverage.gaps(proto, selfID: "me") }
    private var chat: URL { ChatLink.url(message: "space/s/m1/m1")! }

    // MARK: Message level

    @Test func aMessageOnlyIShowsSaysSo() throws {
        let held = message(body: "/command") {
            $0.messageState = 2
            $0.botResponses = [.with { $0.type = 5 }]
        }  // a slash command's own message
        #expect(try mapped(held).via == "Only visible to you")
        #expect(try mapped(held).text == "/command")
        #expect(gaps(held).isEmpty)
        #expect(try mapped(message(body: "hi") { $0.messageState = 1 }).via == nil)
    }
    @Test func anAppsNameCarriesAnAppBadge() throws {
        let app = message(body: "hi") { $0.creator.userID.type = .bot }
        #expect(try mapped(app).via == "App")
        #expect(
            try mapped(
                message(body: "hi") {
                    $0.creator.userID.type = .bot
                    $0.messageState = 2
                }
            ).via == "App · Only visible to you")
    }
    /// An app that needs configuring before it can answer, with no text: Google Chat's wording and its Configure button.
    @Test func setupRequiredWithoutTextSaysWhatTheAppNeeds() throws {
        let proto = message { built in
            built.messageState = 2
            built.creator.userID.type = .bot
            built.botResponses = [
                .with {
                    $0.type = 2
                    $0.requiredAction = 1
                    $0.setupURL = "https://example.com/setup"
                    $0.bot.name = "Board"
                }
            ]
        }
        let shown = try mapped(proto)
        #expect(shown.text.isEmpty && shown.via == "App · Only visible to you")
        let items = try #require(shown.attachments.first?.card?.sections.first)
        #expect(items.contains(.text("Board requires configuration", [])))
        #expect(items.contains(.links([Card.Link(title: "Configure", url: URL(string: "https://example.com/setup")!)])))
        #expect(!items.contains { if case .text("Only visible to you", _, _) = $0 { true } else { false } })  // the message says it
        #expect(gaps(proto).isEmpty)
    }

    // MARK: Rows, buttons

    /// A poll option: its text, its votes, and Vote at the row's end, which sends the action with the card's id.
    @Test func aDecoratedTextsEndButtonIsDrawnAndSends() throws {
        for field in [6, 21] {
            let button = Dynamite_CardButton.with {
                $0.textButton = .with {
                    $0.label = text("Vote", weight: 2)
                    $0.onClick.action = Self.vote
                    $0.type = 1
                    $0.altText = "Vote: A"
                }
            }
            let row = Dynamite_DecoratedText.with {
                $0.text = text("A")
                $0.wrapText = true
                if field == 6 { $0.button = button } else { $0.endButton = button }
            }
            let proto = message([.with { $0.decoratedText = row }])
            let drawn = try card(proto)
            #expect(drawn.id == "c1")
            #expect(
                drawn.sections == [
                    [
                        .row(
                            icon: nil, round: false, label: nil, text: "A", formatting: [],
                            button:
                                Card.Link(title: "Vote", url: chat, action: Self.vote, alt: "Vote: A"))
                    ]
                ])
            #expect(gaps(proto).isEmpty, "\(field)")
        }
    }
    @Test func buttonsKeepTheirLookAndADisabledOneDoesNothing() throws {
        func button(_ configure: (inout Dynamite_TextButton) -> Void) -> Dynamite_CardButton {
            .with { cardButton in
                cardButton.textButton = .with {
                    $0.label = text("B")
                    $0.onClick.action = Self.vote
                    configure(&$0)
                }
            }
        }
        let proto = message([
            .with {
                $0.buttons = [
                    button { $0.type = 3 }, button { $0.type = 4 }, button { $0.color.light = 0x1A73E8 },
                    button {
                        $0.disabled = true
                        $0.onClick = Dynamite_CardOnClick()
                    },  // "Awaiting votes": nowhere to go
                    button {
                        $0.materialIcon.name = "visibility"
                        $0.iconURL = "https://example.com/eye.svg"
                    },
                    button {
                        $0.materialIcon.name = "unknown_icon"
                        $0.iconURL = "https://example.com/i.svg"
                    },
                    .with {
                        $0.imageButton = .with {
                            $0.materialIcon.name = "more_vert"
                            $0.altText = "More"
                            $0.onClick.openLink.url = "https://example.com"
                        }
                    },
                ]
            }
        ])
        guard case .links(let links)? = try card(proto).sections.first?.first else {
            Issue.record("no buttons")
            return
        }
        #expect(links.map(\.look) == [.tonal, .borderless, nil, nil, nil, nil, nil])
        #expect(links[2].filled == true && links[2].color == 0xFF1A_73E8)
        #expect(links[3].disabled == true && links[3].action == nil && links[3].title == "B")
        #expect(links[4].symbol == "eye" && links[4].icon == nil)
        #expect(links[5].symbol == nil && links[5].icon == URL(string: "https://example.com/i.svg"))
        #expect(
            links[6] == Card.Link(title: "", url: URL(string: "https://example.com")!, symbol: "ellipsis", alt: "More"))
        #expect(gaps(proto).isEmpty)
    }

    // MARK: Text

    @Test func boldRunsAndHTMLOnlyTextKeepTheirFormatting() throws {
        let bold = message([.with { $0.textParagraph.text = text("Q", weight: 3) }])
        #expect(try card(bold).sections == [[.text("Q", [TextStyleRange(style: .bold, start: 0, length: 1)])]])
        #expect(gaps(bold).isEmpty)
        let html = message([
            .with {
                $0.textParagraph.text.html =
                    "<b>Q</b><br><i>a &amp; b</i> <font color=\"#ff0000\">r</font><ul><li>x</li><li>y</li></ul><a href=\"https://example.com\">l</a>"
            }
        ])
        guard case .text(let string, let formatting, _)? = try card(html).sections.first?.first else {
            Issue.record("no text")
            return
        }
        #expect(string == "Q\na & b r\n• x\n• y\nl")
        #expect(formatting.contains(TextStyleRange(style: .bold, start: 0, length: 1)))
        #expect(formatting.contains(TextStyleRange(style: .italic, start: 2, length: 5)))
        #expect(formatting.contains(TextStyleRange(style: .color(0xFFFF_0000), start: 8, length: 1)))
        #expect(
            formatting.contains(TextStyleRange(style: .link(URL(string: "https://example.com")!), start: 18, length: 1))
        )
        #expect(gaps(html).isEmpty)
    }
    @Test func aFormattedSectionHeaderIsDrawn() throws {
        let proto = message {
            $0.appAttachments = [
                .with {
                    $0.card.sections = [
                        .with {
                            $0.formattedHeader = text("H", weight: 3)
                            $0.widgets = [.with { $0.textParagraph.text = text("x") }]
                        }
                    ]
                }
            ]
        }
        #expect(
            try card(proto).sections == [
                [.text("H", [TextStyleRange(style: .bold, start: 0, length: 1)]), .text("x", [])]
            ])
        #expect(gaps(proto).isEmpty)
    }
    @Test func aHeaderWithAPictureIsARow() throws {
        let proto = message {
            $0.appAttachments = [
                .with {
                    $0.card.header = .with { header in
                        header.title = text("T")
                        header.subtitle = text("S")
                        header.imageURL = "https://example.com/p.png"
                        header.imageType = 2
                        header.imageAltText = ""
                    }
                    $0.card.sections = [.with { $0.widgets = [.with { $0.divider = .init() }] }]
                }
            ]
        }
        #expect(
            try card(proto).sections.first == [
                .row(
                    icon: URL(string: "https://example.com/p.png"), round: true, label: nil, text: "T\nS",
                    formatting: [
                        TextStyleRange(style: .bold, start: 0, length: 1),
                        TextStyleRange(style: .color(Card.secondaryText), start: 2, length: 1),
                    ])
            ])
        #expect(gaps(proto).isEmpty)
    }

    // MARK: Sections

    /// A poll's voters: the first widget shows, the rest behind the section's own "Show"/"Hide" words.
    @Test func aCollapsibleSectionHidesAllButItsFirstWidgets() throws {
        let control = Dynamite_CollapseControl.with {
            $0.expandButton.textButton.label = text("Show V")
            $0.collapseButton.textButton.label = text("Hide V")
        }
        let proto = message {
            $0.appAttachments = [
                .with {
                    $0.card.sections = [
                        .with { cardSection in
                            cardSection.collapsible = true
                            cardSection.uncollapsibleWidgetsCount = 1
                            cardSection.collapseControl = control
                            cardSection.widgets = ["a", "b", "c"].map { name in
                                .with { $0.textParagraph.text = text(name) }
                            }
                        }
                    ]
                }
            ]
        }
        let section = try #require(try card(proto).sections.first)
        #expect(
            section == [
                .text("a", []), .text("b", []), .text("c", []), .collapse(more: "Show V", less: "Hide V", hidden: 2),
            ])
        #expect(
            Card.shown(section, expanded: false) == [
                .text("a", []), .collapse(more: "Show V", less: "Hide V", hidden: 2),
            ])
        #expect(Card.shown(section, expanded: true) == section)
        #expect(gaps(proto).isEmpty)
        // Without the control's words, Google Chat's own.
        var plain = proto
        plain.appAttachments[0].card.sections[0].clearCollapseControl()
        #expect(try card(plain).sections.first?.last == .collapse(more: "Show more", less: "Show less", hidden: 2))
        // Only the expand words (as the GitHub app's "Advanced filters"): they stay once open, beside the turned chevron.
        var named = proto
        named.appAttachments[0].card.sections[0].collapseControl.clearCollapseButton()
        #expect(try card(named).sections.first?.last == .collapse(more: "Show V", less: "Show V", hidden: 2))
    }
    /// The buttons an app puts under its message (a poll's "End voting") are drawn bare, without a card's box.
    @Test func accessoryButtonsAreBare() throws {
        let proto = message(body: "hi") {
            $0.appAttachments = [
                .with {
                    $0.attachmentID = "accessory_actions"
                    $0.card.sections = [
                        .with {
                            $0.widgets = [
                                .with {
                                    $0.buttons = [
                                        .with {
                                            $0.textButton = .with {
                                                $0.label = text("End")
                                                $0.onClick.action = Self.vote
                                            }
                                        }
                                    ]
                                }
                            ]
                        }
                    ]
                }
            ]
        }
        let drawn = try card(proto)
        #expect(drawn.bare == true && drawn.id == "accessory_actions")
    }

    // MARK: Pictures

    @Test func aPictureOpensItsLinkOrSendsItsAction() throws {
        let linked = message([
            .with {
                $0.image = .with {
                    $0.imageURL = "https://example.com/a.gif"
                    $0.altText = "A"
                    $0.onClick.openLink = .with {
                        $0.url = "https://www.google.com/url?q=x"
                        $0.originalURL = "https://example.com/t"
                    }
                }
            }
        ])
        #expect(
            try card(linked).sections == [
                [
                    .image(
                        URL(string: "https://example.com/a.gif")!, aspect: 16.0 / 9,
                        click: Card.Link(title: "", url: URL(string: "https://example.com/t")!), alt: "A")
                ]
            ])
        #expect(gaps(linked).isEmpty)
        let acting = message([
            .with {
                $0.image = .with {
                    $0.imageURL = "https://example.com/a.gif"
                    $0.onClick.action = Self.vote
                }
            }
        ])
        #expect(
            try card(acting).sections == [
                [
                    .image(
                        URL(string: "https://example.com/a.gif")!, aspect: 16.0 / 9,
                        click: Card.Link(title: "", url: chat, action: Self.vote))
                ]
            ])
        #expect(gaps(acting).isEmpty)
    }
    /// A card's picture loads as the card names it: a size suffix makes Google's image proxy crop and enlarge a GIF.
    @Test func aCardPictureLoadsWithoutASizeSuffix() {
        let proxy = URL(string: "https://lh3.googleusercontent.com/proxy/abc")!
        #expect(RemoteImage.sized(proxy, px: 0) == proxy)
        #expect(RemoteImage.sized(proxy, px: 64) != proxy)
    }
}

/// Card links: contact links stay clickable, blocked schemes stay drawn but disabled, and card text keeps web and
/// contact links.
struct CardLinkTests {
    private static let vote = Wire.encoded(Dynamite_CardAction.with { $0.function = "vote" })
    private func text(_ string: String) -> Dynamite_FormattedText {
        .with { $0.segments = [.with { $0.run.text = string }] }
    }
    private func message(_ widgets: [Dynamite_CardWidget]) -> Dynamite_Message {
        .with { built in
            built.id.messageID = "m1"
            built.id.parentID.topicID.topicID = "m1"
            built.creator.userID.id = "bot1"
            built.appAttachments = [
                .with {
                    $0.attachmentID = "c1"
                    $0.card.sections = [.with { $0.widgets = widgets }]
                }
            ]
        }
    }
    private func card(_ proto: Dynamite_Message) throws -> Card {
        try #require(DynamiteMapper.message(proto, in: "space/s", selfID: "me", people: [:])?.attachments.first?.card)
    }
    private func gaps(_ proto: Dynamite_Message) -> [String] { MessageCoverage.gaps(proto, selfID: "me") }

    /// A card's link is a web page or a contact link (`mailto:`, `tel:`): a crafted card can't hand `file:` or an app's
    /// scheme to LaunchServices.
    @Test func aCardsLinkMustBeAWebOrContactLink() {
        func onClick(_ url: String) -> Dynamite_CardOnClick {
            .with { $0.openLink = .with { $0.originalURL = url } }
        }
        #expect(DynamiteMapper.openLink(onClick("https://example.com/plan")) == URL(string: "https://example.com/plan"))
        #expect(DynamiteMapper.openLink(onClick("http://example.com/plan")) == URL(string: "http://example.com/plan"))
        #expect(DynamiteMapper.openLink(onClick("mailto:team@example.com")) == URL(string: "mailto:team@example.com"))
        #expect(DynamiteMapper.openLink(onClick("tel:+15551234")) == URL(string: "tel:+15551234"))
        #expect(DynamiteMapper.openLink(onClick("file:///etc/passwd")) == nil)
        #expect(DynamiteMapper.openLink(onClick("smb://server/share")) == nil)
    }
    /// Buttons keep contact links working; one with a scheme Parley blocks stays drawn, disabled, even with an action.
    @Test func aCardButtonKeepsContactLinksAndDisablesBlockedOnes() throws {
        func button(_ link: String, label: String, action: Bool = false) -> Dynamite_CardButton {
            .with { button in
                button.textButton = .with {
                    $0.label = text(label)
                    $0.onClick.openLink = .with { $0.originalURL = link }
                    if action { $0.onClick.action = Self.vote }
                }
            }
        }
        let proto = message([
            .with {
                $0.buttons = [
                    button("mailto:team@example.com", label: "Mail"),
                    button("tel:+15551234", label: "Call"),
                    button("file:///etc/passwd", label: "Blocked"),
                    button("smb://server/share", label: "Blocked Action", action: true),
                ]
            }
        ])
        guard case .links(let links)? = try card(proto).sections.first?.first else {
            Issue.record("no buttons")
            return
        }
        #expect(links.map(\.title) == ["Mail", "Call", "Blocked", "Blocked Action"])
        #expect(
            links.map(\.url) == [
                URL(string: "mailto:team@example.com")!, URL(string: "tel:+15551234")!,
                URL(string: "file:///etc/passwd")!, URL(string: "smb://server/share")!,
            ])
        #expect(links[0].disabled == nil && links[1].disabled == nil)
        #expect(links[2].disabled == true && links[3].disabled == true && links[3].action == nil)
        #expect(gaps(proto).isEmpty)
    }
    /// A card paragraph's links keep web pages and contact links; any other scheme stays plain text, whether HTML or
    /// formatted runs.
    @Test func cardTextKeepsWebAndContactLinks() throws {
        func run(_ href: String) -> Dynamite_Message {
            message([
                .with {
                    $0.textParagraph.text = .with {
                        $0.segments = [
                            .with {
                                $0.run.text = "x"
                                $0.link.text = "x"
                                $0.link.href = href
                            }
                        ]
                    }
                }
            ])
        }
        let html = message([.with { $0.textParagraph.text.html = "<a href=\"file:///etc/passwd\">x</a>" }])
        guard case .text(let string, let formatting, _)? = try card(html).sections.first?.first else {
            Issue.record("no text")
            return
        }
        #expect(string == "x" && formatting.isEmpty)
        let blocked = run("smb://server/share")
        guard case .text(let blockedString, let blockedFormatting, _)? = try card(blocked).sections.first?.first else {
            Issue.record("no blocked run text")
            return
        }
        #expect(blockedString == "x" && blockedFormatting.isEmpty)
        let contact = run("mailto:team@example.com")
        guard case .text(let contactString, let contactFormatting, _)? = try card(contact).sections.first?.first else {
            Issue.record("no contact run text")
            return
        }
        #expect(contactString == "x")
        #expect(
            contactFormatting == [
                TextStyleRange(style: .link(URL(string: "mailto:team@example.com")!), start: 0, length: 1)
            ])
        #expect(gaps(html).isEmpty && gaps(blocked).isEmpty && gaps(contact).isEmpty)
    }
}

extension NetworkTests { @Suite struct CardEngineBackendTests: NetworkSuite {} }

extension NetworkTests.CardEngineBackendTests {
    /// An app or the server refusing a card's action answers status 4 with why: the backend throws it, and the store
    /// says it as Google Chat does, naming the app.
    @Test func aRefusedCardActionSaysWhy() async throws {
        let refusal = Dynamite_ClickCardResponse.with {
            $0.field1 = 4
            $0.status = .with {
                $0.code = 7
                $0.message = "Not allowed here"
            }
        }
        let (backend, _) = try await Self.connected([try Self.proto(refusal)])
        await #expect(throws: DynamiteError.appRefused("Not allowed here")) {
            _ = try await backend.clickCard("dm/a/t1/h1", card: "c1", action: CardFixtures.reply, inputs: [])
        }
    }
}

extension CardActionTests {
    @MainActor @Test func theStoreNamesTheAppThatRefused() async throws {
        let fake = FakeBackend()
        let store = ChatStore(backend: fake)
        await store.start()
        let message = try #require(store.history.messages.first)
        await fake.refuseNextCardClick("Not allowed here")
        await store.clickCard(message, card: nil, action: CardFixtures.reply, inputs: [])
        #expect(store.error == "\(message.sender.name) is unable to process your request. Not allowed here")
    }
}
