# Word Origins

Use the deployment command for every change destined for the installed dictionary. It installs the change and refreshes Brave’s and other apps’ macOS Look Up helpers.

- After editing the stylesheet, run `python3 ~/WordOrigins/deploy.py`.
- After rebuilding the dictionary, run `python3 ~/WordOrigins/deploy.py --bundle "/path/to/Word Origins.dictionary"`.
- Check the command’s exit status and helper report before calling the deployment complete. Direct copies into `~/Library/Dictionaries/` bypass the refresh.

Verify entries through Dictionary Services or offscreen WebKit. Keep the user’s active windows, tabs, and popups undisturbed. See `README.md` for build instructions and deploy behavior.
