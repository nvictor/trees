# Trees

See which repositories have local work.

Choose the folder that holds your repositories. The ones with something to commit, push, pull or resolve come first, as cards. The rest stay out of the way as icons.

![Trees showing repositories with local work above the ones that are up to date](docs/demo.png)

- Pull, commit and push from the card. The number beside each button is how much is waiting.
- Choose which files go into a commit. Unfinished messages are kept for each repository.
- Find, switch and create branches in one field.
- Open conflicts in your editor, then continue or abort the merge.
- Trees fetches in the background, but never pulls by itself, never force pushes, and asks before it merges or rebases.
- Choose a font, weight and text size in Settings, or press Command-Plus and Command-Minus to change the size.
- Uses the Git already on your Mac, with your settings and credentials. If a host needs a sign-in, Trees asks once and Git saves it. For GitHub, it can also use the sign-in of the GitHub CLI.

Requires macOS 15.5 or later and Apple Silicon.

## Draft a message with Twig

In a local build with Twig, open the commit popover, check the files you want and click **Draft with Twig** with the message field empty. Review the result, edit it or click **Undo draft**. Drafting runs on your Mac and never commits or pushes. Trees keeps your manual text and leaves the commit buttons available if Twig declines or the model is missing.

When the checked files exactly match the staged files, Twig sees only staged changes, including partially staged hunks. For any other selection, Trees commits the working copies of the checked files, so Twig reads those versions. The current model supports up to 16 files and 64 KiB of patch text.

### Local setup

Keep the native Swift package in a sibling directory named `twig` next to `Trees`. Open `Trees/Trees.xcodeproj` after both checkouts are in place. TreesCore links Twig when the neural library is present. A checkout without it builds the manual editor.

The frozen model is private and stays outside the app bundle. To provision another local build with an authorized copy, run from the Trees repository root.

```sh
folder="$HOME/Library/Application Support/Trees"
mkdir -p "$folder"
test -e "$folder/paired-v2.twig" || install -m 600 ../twig/.local/paired-v2/model.twig "$folder/paired-v2.twig"
cd TreesCore
TWIG_MODEL="$folder/paired-v2.twig" swift test -c release
```

The test suite uses `TWIG_MODEL` to opt into the private inference test. The app reads the Application Support file on the first request. Restart Trees after changing that file.
