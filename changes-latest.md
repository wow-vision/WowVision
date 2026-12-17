### Summary
A small release after 1.1.1. On WoW: Forever, if you use the Forever Fishing addon and WowVision went silent while you fished, this release fixes it: that addon's Focus Splash Sound setting mutes the volume speech can depend on, and WowVision now turns it off. Forever Fishing's settings window can also be read. In all versions, the game's confirmation boxes read everything they show, such as the cost of resetting your talents.

The full manual is online, in English and German: [WowVision documentation](https://wow-vision.github.io/WowVision/).

### All Versions
* Popups: the game's confirmation boxes now read every part they show, not only the question and the buttons. Each part is a stop of its own between the two, in the order the game shows them:
    * The amount of money under the text, for example the cost of resetting your talents, of a bank slot, or the charge on a letter sent cash on delivery. It reads as coins, "1 Gold".
    * A second paragraph under the question, and the line that says what to type to confirm.
    * The item the box is about, with its count. Space reads its tooltip.
    * The money input of boxes that ask for an amount (a guild bank deposit): Gold, Silver and Copper as text boxes. Tab moves through them and reads each; before, the game's Tab went round the three boxes without a word.
    * A dropdown, an extra button after the usual ones, and a Close button, in the few boxes that have them.

### Forever
* Trainers: a safeguard for a service that could not be reached in the list after a purchase and turned up later while scrolling. WowVision now checks the game's service list against the trainer's own data while the window is open. When the two stay out of step (the list holds another number of services than the trainer has, or a row shows another service than the trainer has there), the game's list is rebuilt, with the scroll position kept. Each case is written to the saved WowVisionDump data, so it can be confirmed whether this was the cause. In the hunter's Beast Training window the list is only checked, not rebuilt.
* Forever Fishing: WowVision turns off that addon's Focus Splash Sound setting the first time it finds it on, and says so. The setting mutes music, ambience and dialogue while the fishing window is open, and could silence speech until the window was closed. If you turn it on again, it stays on, unless an update of Forever Fishing or its own reset puts its settings back to their defaults.
* Forever Fishing: its settings window (/fish settings, or the new button on the fishing window screen, Shift+F7) is read, with everything in it: the pages, check boxes, menus, sliders, key bindings and event sounds, and the reset question, the key assignment and the bug report that open from it.
