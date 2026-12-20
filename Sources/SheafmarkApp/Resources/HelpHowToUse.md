# Help > Features and Usage guide

Welcome to **Sheafmark**! This step-by-step guide explains how to use every everyday feature of the app in plain, simple language.

## Your Single-Window Workspace (4 Columns)
1. **Folders Column (Far Left):** Holds your **Inbox**, **Custom Instructions**, **AI memories** Markdown overview, and nested **Projects**.
2. **Folder Contents & Search (Second Column):** Includes the blank **Vault Search** box and lists notes inside the selected folder.
3. **Chat & Reading Area (Center-Right):** Pure text prompt input and model dropdown selector (no microphone or voice feature).
4. **Details Panel (Far Right):** Scoped instructions, **Cloud-Private** folder switch, **Catalogue Scheme** picker, `+ File / + Folder` attachments, and `+` Reference links.

## Everyday Steps
1. **Choose Your Storage Folder & Auto-Learn Memories:** Defaults to a folder inside **Documents**; click **Switch Folder…** anytime to choose **iCloud Drive** or a local **Google Drive** folder. Whenever you add or edit Markdown (`.md`) files inside your Vault Finder folder, Sheafmark automatically detects them, updates its local search index, and analyses, categorises, groups, sorts, and remembers your data at first touchpoint starting at the **sentence level** (using the encapsulated paragraph first, falling back to surrounding paragraphs, then the entire note, and finally the entire dataset) under your active **Catalogue Scheme** (`LCC (Default)`, `1876 Decimal`, or `ANZSRC 2020`). Changing the **Catalogue Scheme** in the Details Panel immediately re-groups and re-sorts your **AI memories** overview (`AI memories/ai_memories_index.md`) and optional CSV exports, while **Cloud-Private** folders stay strictly local on your Mac.
2. **Start a New Conversation:** Click **New Conversation** (or use your own custom shortcut if assigned in **Settings > Shortcut Keys**). Every message saves automatically right as you chat; starting a conversation or clicking a conversation title checks for external file edits. If you close the window with the red close button, click the Sheafmark Dock icon or **Window > Show Sheafmark** to reopen it cleanly.
3. **Select & Reorder AI Models:** Pick your preferred model from the chat or folder dropdown, and drag to customize the menu order in **Settings > AI Models**. If a free model is busy or reaches its limit, the chat pauses and never switches to a paid model automatically.
4. **Pin Notes in `Custom Instructions`:** Pin one or more Markdown notes inside **Custom Instructions** to keep them in active memory across chats, and unpin anytime without deleting them.
5. **Turn On Open-Web Search (`+` Button in References):** Chats stay private to your vault by default. Click `+` next to **References** and enter a search engine address (such as Google, Bing, or DuckDuckGo) to enable your selected model's built-in web search tool (with a plain `Sources:` list beneath web replies). Remove the row to return to vault-only mode.
6. **Delete or Edit Notes:** Asking in chat to forget a topic replies **"Request denied"**. Use **File > Delete Note…** to move a note to the Mac Trash and clear local index entries, or click **Reveal Vault Folder in Finder** to edit text directly. Local edits do not erase data previously transmitted to external AI services or cloud backups.
7. **Switch Between Light Mode & Dark Mode:** Open **Settings > Open Sheafmark Settings…** (on the alphabetical menu bar alongside **Edit**, **File**, **Help**, **View**, and **Window**) and choose the **Appearance** tab to switch between Light Mode, Dark Mode, and Auto mode using high-contrast Black/White surfaces and crisp outlines (keeping only active interactive accents blue).
8. **View & Customize Shortcut Keys:** On a fresh installation or first startup, **no shortcut keys are assigned** by default. Open **Help > Shortcut Keys** to view an alphabetical guide of all app elements and their active shortcut keys, or open **Settings > Shortcut Keys** to assign, change, or clear shortcut keys for any part of Sheafmark.

## Boolean & Tag Vault Search Guide
Filter conversations and notes live inside the **Vault Search** box (or on any prompt line starting with `search:`). Queries run strictly in volatile memory and are never logged to disk.

- **Exact Phrase & Grouping:** Use `"exact phrase"`, `(A OR B)`, `A | B`, `AND` (or space), `-exclude`, and `-(archive OR draft)`. Precedence evaluates `( )` first, then `-` / `NOT`, then `AND`, then `OR` / `|`.
- **Wildcards & Proximity:** Match stems with `prefix*` and nearby words with `AROUND(5)`.
- **Tag & Untagged Triage:** Use `has:tag` (or `is:tagged`) to list tagged notes, `is:untagged` or `-has:tag` to find untagged notes, and `tag:<name>`, `-tag:<name>`, or `tag:prefix*` to filter specific `#tags` (with no space after the colon or minus).
- **Scoped Fields & Dates:** Narrow matches with `intitle:`, `inheader:`, `filename:`, `inpath:`, `filetype:`, `after:YYYY-MM-DD`, `before:YYYY-MM-DD`, `is:pinned`, and `is:private`.
