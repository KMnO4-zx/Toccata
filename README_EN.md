<p align="center">
  <img src="shared/branding/toccata-app-icon.png" alt="Toccata" width="96">
</p>

<h1 align="center">Toccata</h1>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>

<p align="center">
  <strong>Capture ideas. See your effort.</strong><br>
  <em>Curious about your net active thinking time?</em>
</p>

<p align="center">
  <a href="https://github.com/KMnO4-zx/Toccata/releases">Download</a> ·
  <a href="develop.md">Developer Guide (Chinese)</a> ·
  <a href="CONTRIBUTING.md#english">Contribute</a> ·
  <a href="LICENSE">Apache-2.0</a>
</p>

## Why I Built This

I never used to bother with to-do apps. Keeping everything in my head worked just fine. Then work and study started piling up, and I finally needed somewhere to write things down.

My needs were simple: quickly see what I'd finished and what was still left to do, then pull up the week's tasks to write my weekly report. So I tried TickTick. I hated using it, and they still wanted my money!

**No way. So I built my own.**

I also really wanted to build something that tracks **“net active thinking time.”** Of all those hours at my computer every day, how much of that time is my mind actually active? Since I was already building my own app, I figured I'd add that too.

The name comes from [toccata](https://www.dictionary.com/browse/toccata), a piece of music for the keyboard. Its root is the Italian *toccare*, meaning “to touch.” I like that connection: fingers touch keys, and thoughts slowly become something you can see.

## To-Do Management

- **Capture on the fly**: open the menu bar window to add or edit tasks, with completed and pending items in view.
- **Organize at your pace**: break tasks into subtasks in the main window, write details in Markdown, set dates, and browse the task calendar.
- **Sort and pin**: reorder or pin whole task groups in the main window and menu bar, with subtasks following their parent. Sort by creation time, name, or planned date.
- **Completion motion**: completing a task slides the whole group into the completed section and drops its pin; respects Reduce Motion.
- **Update beacon**: a launch-time check lights an orange dot beside the sidebar version when a new release is available; update from About.
- **Guided install**: the DMG opens with a drag-to-Applications guide and a three-step first-launch walkthrough.
- **Review your week**: gather completed and unfinished tasks, copy them with one click, and use them as the starting point for your weekly report.

![The workspace shows tasks and Markdown details alongside the quick capture panel in the menu bar](images/en/todo-management.png)

## Keyboard & Apps

There's something else I want to know: of all the time I spend at my computer, how much of it am I actually active? Taking a screenshot every few seconds and asking AI to analyze what I'm doing leaves me uneasy about privacy. So I turned to keyboard input.

My thinking is simple: **to the computer, I'm providing input; to myself, I'm producing output. When we're producing output, our minds are definitely active.** At that moment, the connection between me and the computer is right there, at the fingertips of both hands.

> And there's the connection: Toccata comes from the Italian *toccare*, “to touch.”

I want to use the keyboard to record the time I spend putting something out into the world. I call it **“net active thinking time.”** Honestly, I find that idea pretty sexy 🤔

Open **Time & activity → Keyboard & Apps** and choose today, yesterday, the last 7 days, this week, the last 30 days, or a custom range of up to 14 days. Keyboard active time, key presses, Fn hold time, and the charts below update together.

- **App activity** shows each app’s share of active time. Hover over a segment or legend label to see the duration and key count. Click to pin the details and click again to unpin.
- The **Activity calendar** sits below the app usage bar. It starts expanded and you can collapse it at any time. Pick a day from the past year or a calendar year to see that day’s statistics. One click takes you back to your previous range.
- Each cell in the **activity timeline** covers 15 minutes. You can choose a separate range for the timeline. It follows the page again the next time you change the range at the top.
- The **keyboard heatmap** highlights frequently used keys and responds as you type.
- **Share** lets you preview, copy, or save a PNG for the selected period. It shows keystrokes in 15-minute intervals for a single day or daily counts for longer periods, a keyboard heatmap, and app shares by active time and keystrokes. Once you enable and sync AI activity, the image also includes the token timeline, total tokens, request count, and each tool’s share of tokens.
- **Local records**: key codes, timestamps, hold durations, and associated apps are recorded on your Mac. Capture takes no screenshots and records no audio.

![Keyboard and Apps shows a week of app usage, activity timelines and a keyboard heatmap alongside a year of activity](images/en/keyboard-activity.png)

<details>
  <summary>View a daily share image with keystrokes and AI usage in 15-minute intervals</summary>
  <p align="center">
    <a href="images/en/activity-share.png"><img src="images/en/activity-share.png" width="380" alt="Daily keystroke and token timelines, a keyboard heatmap, and app shares by active time and key count"></a>
  </p>
</details>

> “Net active thinking time” is the idea behind this project. The actual duration is estimated from keyboard activity; it cannot directly measure thought or capture all the effort spent reading and thinking. Fn hold time serves as an estimate of spoken output and may also include shortcut use. See the [counting rules (Chinese)](develop.md#按键次数与活跃时间计算). The screenshots above use demo data.

## AI Activity

Open **Time & activity → AI activity**, select the tools you want to track, and choose **Enable AI activity**. Toccata reads local usage from Claude Code, Codex, OpenCode, Kimi Code, ZCode, DeepSeek Harness, and Antigravity without a gateway. It checks enabled tools each time you open the page. Click **Refresh** to check again.

Today, Yesterday, and custom single-day ranges default to five-minute intervals, with 15-minute and hourly options. This week, the last seven days, and other two- to seven-day ranges default to hourly intervals, with three-hour and daily options. Longer periods use daily totals.

Switch between lines and bars in the five-minute view for a single day or the hourly view for **This week** and **Last 7 days**. The blue and purple lines show each interval’s share of total keystrokes and tokens, respectively. Hover over a legend item to highlight its line. **Smooth lines** affects only the display. Toccata remembers both settings.

**Rhythm synchrony** measures how closely the two shares rise and fall together. When both move clearly in the same direction, direction counts for 70% and slope similarity for 30%. Direction carries less weight when either change is very small. Opposite changes or movement in only one share score zero. Darker green marks below the time axis indicate stronger synchrony.

The overall score is the root mean square of the step scores, with more weight given to larger changes. A score of 100 requires identical changes in both shares at every step. Click the score for an example and data requirements.

The summary below the chart shows totals for the selected period. Hover to see actual keystrokes and tokens for one interval, then move the pointer away to return to the totals. Click to pin an interval and browse with the left and right arrow keys. Click the same interval again or press Esc to unpin it.

Total tokens include uncached input, output (including reasoning), cache reads and cache writes. Hover over a segment or legend label to see the token and request counts.

- **Token share by model** follows the selected period and tool. Identical model names are grouped together. Click a segment or name to blur it and click again to reveal it. You can blur multiple names. Toccata remembers your choices on this Mac. This only changes the display and keeps percentages and usage visible.
- **Token share by tool** shows the distribution for the selected period in each tool’s brand color. Click to filter the chart and model shares, then click again to show all tools. The Mac-wide key count and the tool shares stay unchanged.

![AI Activity shows seven days of keystroke and token shares, their rhythm synchrony score, and token shares by model and tool using sample data](images/en/ai-activity.png)

Tracking is off by default. Each newly detected tool needs your approval. Session files may contain conversation text. Toccata processes them locally and stores model names, counts, timestamps, and hashes for deduplication. It saves no conversation text or credentials. Turning off a tool in **General settings** clears its statistics from Toccata and leaves the original sessions intact. [Local usage counts (Chinese)](develop.md#ai-活动) may differ from your provider’s bill.

## Get Started

For **Apple Silicon Macs · macOS 13+**. Download the DMG from [Releases](https://github.com/KMnO4-zx/Toccata/releases), then drag `Toccata.app` into Applications.

Once you have a version with in-app updates, use **About Toccata → Check for Updates** to download a newer release, then choose **Install and Restart**. Downloads can be cancelled or retried; tasks and keyboard records are saved before installation. The release page remains available when there is no compatible package. Older versions need one manual upgrade first.

Keyboard tracking requires permission under **System Settings → Privacy & Security → Input Monitoring**. Task management works independently.

Toccata stays in the menu bar and shows a Dock icon by default. Hide it under **Settings → General settings**. Click its menu bar icon to add and manage tasks, or right-click and choose **Open Workspace** for the full interface. Closing the workspace keeps Toccata running in the background; choose **Quit Toccata** to stop the app.

**Settings → General settings** brings together appearance, language, water reminders, launch at login, Dock visibility, and About. The appearance, language, and About shortcuts remain at the bottom left. Launch at login is off by default.

The menu bar panel also includes **Activity overview**, with Keyboard and Apps pages for today or yesterday. The Keyboard page shows a per-key heatmap and 15-minute activity segments with hover details. The scrollable Apps page lists every app by active time, showing both active time and key presses. Set **Default menu bar page** to Task management, Task calendar, or Activity overview under General settings. Task management is the default; each reopening uses your configured page.

Open General settings, or right-click the menu bar icon and choose **Water reminders…** to enable reminders based on key presses. The default interval is 8,192 presses, with a fresh count each day. You can change the interval and send a test notification. Enabling reminders requires notification permission; counts use the existing input monitoring records. Reminders continue with the workspace closed and stop when you quit the app.

Want to make it your own? Build instructions and development notes are in [develop.md (Chinese)](develop.md).

## Contributing

Contributions to code, documentation, translations, and testing are welcome. See the [contribution guide](CONTRIBUTING.md#english). The Windows port is looking for contributors: discuss ideas and pick a feature in [Windows support #1](https://github.com/KMnO4-zx/Toccata/issues/1), with client work in [apps/toccata-windows/](apps/toccata-windows/README.md#english).

## Thanks 🙏

- <img src="images/logos/kimi.png" width="20" height="20" alt="Kimi Logo"> &nbsp; Thanks to the **[Kimi Global Ambassador Program](https://www.kimi.com/zh-cn/lp/kimi-ambassador)**. Kimi K3.1 Pro is a great model for visual design!
- <img src="images/logos/openai-rounded.svg" width="20" height="20" alt="OpenAI Logo"> &nbsp; Thanks to the **[OpenAI Codex for Open Source program](https://developers.openai.com/community/codex-for-oss)** for giving me 12 months of ChatGPT Pro. GPT 6 Astra is a great coding model!
- <img src="images/logos/volcengine.png" width="20" height="20" alt="Volcengine Logo"> &nbsp; Thanks to the **[Volcengine Hero Program](https://developer.volcengine.com/)**. Doubao's multimodal capabilities are excellent!
- <img src="images/logos/datawhale.png" width="20" height="20" alt="Datawhale Logo"> &nbsp; Thanks to **[Datawhale](https://datawhale.cn/)**. A place to meet wonderful people on the same journey.
