import Foundation

// A routine's folder, one-time codes and Messages, listed when the user
// let agents have them. Part of Mcp.registry (McpTool).

extension Mcp {
    static let messageTools: [McpTool] = [
        McpTool("folder_update", .overwrite("Update Folder"),
                "Only when a routine told you it keeps a folder: every page that belongs in it now, best first, at most 20, each with a url, a short title and words for the row's end. Pages it holds that you leave out go; a page said gone stays one run more, with its reason.",
                ["items": ["type": "array", "items": ["type": "object", "properties": [
                            "url": ["type": "string"],
                            "title": ["type": "string", "description": "A few words: what it is"],
                            "words": ["type": "string", "description": "One to four words for the row's end: a price and its change, a date, New"],
                            "loud": ["type": "boolean", "description": "It needs a look now"],
                            "gone": ["type": "boolean", "description": "It was in the folder and no longer belongs; words say why"]],
                            "required": ["url", "title"]]]],
                required: ["items"],
                subs: false, when: { $0.keepsFolder }) { name, input, id in
            let got = ask(["do": "agent-folder-update", "items": input["items"] as? [[String: Any]] ?? []])
            return done(got) { text(got["text"] as? String ?? "") }
        },
        McpTool("mail_code", .read("Read Mailed Code", outside: true),
                "Read the one-time code the tab's own site mailed to the user in the last `minutes` (default 10), from their Gmail. Only that site's codes, with purpose, amount, merchant, card and expiry where the mail says them. Used or superseded codes are excluded.",
                ["tab": tab, "minutes": ["type": "number"]],
                required: ["tab"],
                subs: false, when: { $0.mailCodes }) { name, input, id in
            let got = patient(["do": "agent-mail-code", "id": id ?? "", "minutes": input["minutes"] as? Double ?? 10])
            return done(got) { text(got["text"] as? String ?? "") }
        },
        McpTool("messages", .read("Read Messages"),
                "The user's Messages (iMessage and texts): with no chat, their chats, most recent first, each with its last line; with chat (an identifier from that list, a number, an address or a group's name), that chat's last messages, oldest first. Read these before writing to someone, to match how the user writes to them.",
                ["chat": ["type": "string"], "limit": ["type": "number"]],
                subs: false, when: { $0.messages }) { name, input, id in
            var request: [String: Any] = ["do": "agent-messages"]
            if let chat = input["chat"] { request["chat"] = chat }
            if let limit = input["limit"] { request["limit"] = limit }
            let got = ask(request)
            return done(got) { text(got["text"] as? String ?? "") }
        },
        McpTool("send_message", .risky("Send Message"),
                "Send a message through Messages to a phone number or an address. The user sees the whole text first and says yes.",
                ["to": ["type": "string"], "text": ["type": "string"]],
                required: ["to", "text"],
                subs: false, when: { $0.messages },
                refuse: McpTool.subagentsCantSend) { name, input, id in
            let got = patient(["do": "agent-message-send", "to": input["to"] as? String ?? "", "text": input["text"] as? String ?? ""])
            return done(got) { text("Sent.") }
        },
        McpTool("messages_code", .read("Read Texted Code"),
                "Read the latest one-time code from the user's Messages (texts from the last `minutes`, default 10), the user may be asked first on the tab it is for.",
                ["tab": tab, "minutes": ["type": "number"]],
                required: ["tab"],
                subs: false, when: { $0.messages },
                refuse: McpTool.subagentsCantAsk) { name, input, id in
            let got = patient(["do": "agent-sms", "id": id ?? "", "minutes": input["minutes"] as? Double ?? 10])
            return done(got) { allowed(got, text(got["text"] as? String ?? "")) }
        },
    ]
}
