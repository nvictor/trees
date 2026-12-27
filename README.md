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

Open the commit popover, check the files you want and click **Draft with Twig** with the message field empty. Review the result, edit it or click **Undo draft**. Drafting runs on your Mac and never commits or pushes. Trees keeps your manual text and leaves the commit buttons available if Twig declines.

When the checked files exactly match the staged files, Twig sees only staged changes, including partially staged hunks. For any other selection, Trees commits the working copies of the checked files, so Twig reads those versions. The current model supports up to 16 files and 64 KiB of patch text.

### Build with Twig

Twig is a private Swift package that includes its model. Keep it in a sibling directory named `twig` next to `trees`, then open `Trees/Trees.xcodeproj`. A checkout without it builds the manual editor.

The release build checks out the Twig commit pinned in `.github/workflows/release.yml`. Update it there to ship a newer Twig.
