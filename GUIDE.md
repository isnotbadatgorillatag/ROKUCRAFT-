# RokuCraft: Step-by-Step Beginner Guide

This guide shows you how to turn your Roku TV into a Minecraft server and then play on it from your computer.
You don't need to know any programming. Do every step in order and don't skip any.
Each step tells you exactly what to press and what you should see.

It takes about **15–20 minutes** the first time.

---

## Part 0: What you need

Check that you have all of these before you start:

| # | Thing | Notes |
|---|---|---|
| 1 | **A Roku TV, or a Roku stick or box** | It was tested on a TCL 43S421. Other Roku devices should also work. Samsung, LG, Android TV and Fire TV **will not work**. |
| 2 | **The TV's remote** | You need the Home, arrow, OK and ✱ (star) buttons. |
| 3 | **A Windows, Mac or Linux computer** | This is the computer you play Minecraft on. |
| 4 | **Minecraft: Java Edition** (the paid PC version) | **Bedrock Edition** (Windows Store, Xbox, phone or console) **will not work**. |
| 5 | **Both on the same home network** | The TV and the computer must use the same router. Wi-Fi or cable both work. |

> 💡 **What is a "server"?** A server is the computer that runs the Minecraft world.
> Here, your **TV** is the server. Your **computer** is where you play: it connects to the TV
> the same way you'd join a friend's world.

---

## Part 1: Find your TV's IP address

The **IP address** is your TV's "house number" on your home network. It looks like four numbers
with dots between them, for example `192.168.1.57`. You'll need it several times, so write it down.

1. On the Roku remote, press **Home** (the house button).
2. Go to **Settings** and press **OK**.
3. Go to **Network** and press **OK**.
4. Go to **About** and press **OK**.
5. Find the line that says **IP address** and write the number down on paper.

```
My TV's IP address: ____.____.____.____
```

---

## Part 2: Turn on Developer Mode on the TV (one time only)

Developer Mode is a hidden Roku setting. It lets you install apps that aren't in the Roku store, like this one.

1. Press **Home** so you're on the Roku home screen.
2. Press these buttons on the remote **slowly, in exactly this order**:

   ```
   Home  Home  Home   Up  Up   Right  Left  Right  Left  Right
   ```

   That's **Home 3 times**, **Up 2 times**, then **Right, Left, Right, Left, Right**.
3. A screen called **Developer Settings** (or "Developer Mode") appears.
   * If it doesn't appear, press Home and try the button order again more slowly.
4. The screen shows a web address like `http://192.168.1.57`. This will vary as this ip address is an example. the IP address from Part 1 also is an example. only use the one on your device.
5. Choose **Enable installer and restart** and press **OK**.
6. A license agreement appears. Choose **I Agree**.
7. The TV asks you to **make a password**.
   * Type any password you'll remember, like `minecraft123`.
   * **Write it down.** You'll need it in Part 4.
   ```
   My Roku developer password: ______________
   ```
8. Choose **Set password and reboot**. The TV turns off and back on. Wait until you see the home screen again (1–2 minutes).

✅ Developer Mode is now on. You never have to do Part 2 again on this TV.

---

## Part 3: Download the RokuCraft app file

1. On your **computer**, open a web browser (Chrome, Edge, Firefox or Safari).
2. Go to the releases, and download the rokucraft.zip file. not the source!

3. A file called **`rokucraft.zip`** downloads, usually into your **Downloads** folder.
4. **Do NOT unzip it and do NOT open it.** Leave it as it is. The TV needs the zip file exactly as you downloaded it.

> ⚠️ **Common mistake:** the green **"Code → Download ZIP"** button on GitHub gives you a *different*
> zip, with the whole project inside it. **The TV can't install that one.** Use the link above.

---

## Part 4: Install RokuCraft on the TV

1. Make sure the TV is **on**.
2. On your **computer's** web browser, type your TV's IP address into the address bar with `http://` in front of it, then press Enter. For example:
   ```
   http://192.168.1.57
   ```
3. A login box pops up:
   * **Username:** `rokudev` (type it exactly like this, all lowercase)
   * **Password:** the password you made in Part 2
4. You'll see the **Development Application Installer** page.
5. Click **Upload** and pick the **`rokucraft.zip`** file from your Downloads folder.
6. Click **Install** (on some TVs it says **Install with zip**, **Replace**, or **Update**).
7. Wait a few seconds. The page should say **Install Success** (or "Identical to previous version", which also means it's fine).
8. Look at the **TV**. RokuCraft opens by itself.

### What you should see on the TV

The TV shows a dark screen with text like this:

```
RokuCraft
Server address:  (THE IP YOUR TV GAVE YOU):25565     (Minecraft Java 1.21.1, offline mode)
TPS 20 | avg tick ... ms | players 0 | chunks loaded ...
```

plus a log with messages. **The server is now running.** Leave the TV on this screen.

---

## Part 5: Get Minecraft version 1.21.1 on your computer

The server **only** works with Minecraft **1.21.1**. Any other version gets refused.

1. Open the **Minecraft Launcher** on your computer and log in.
2. Choose **Minecraft: Java Edition** on the left.
3. Click **Installations** at the top.
4. Click **New installation**.
5. **Name:** type `RokuCraft`.
6. **Version:** click the drop-down and choose **release 1.21.1**. It's important that it's exactly **1.21.1**, not 1.21 or 1.21.4.
7. Click **Create**.
8. Hover over your new **RokuCraft** installation and click **Play**.
   * The first time, it downloads 1.21.1, which takes a minute or two.

---

## Part 6: Join the TV server

1. In Minecraft, click **Multiplayer**.
   * If a warning about third-party servers appears, tick the box and click **Proceed**.
2. Click **Add Server**.
3. **Server Name:** type `RokuCraft` (or anything you like).
4. **Server Address:** type your TV's IP address, e.g. `192.168.1.57`.
   * You don't need to add `:25565`, because that's the normal Minecraft port.
5. Click **Done**.
6. The server appears in the list with its message and a green signal-bars icon. 🎉
7. Double-click it, or click it and then **Join Server**.
8. Wait. **The first join takes a while** (up to about 30 seconds), because the TV is building the world around you.
9. You're in! Play Minecraft like normal.

> 🐢 **It's normal for the world to load slowly and for movement to feel a little laggy.**
> Your TV is a lot slower than a gaming computer. Walk slowly at first so new land has time to appear.
> Part 9 shows how to make it faster.

### Friends joining

Friends on the **same home Wi-Fi** do Part 5 and Part 6 on their own computers, using **the same TV IP address**.
Up to **4 players** can be on at once.

---

## Part 7: Everyday use

### Starting the server next time

1. Press **Home** on the Roku remote.
2. Find **RokuCraft** in your list of apps. It may have a small "dev" label.
3. Press **OK** to open it.
4. Join from Minecraft as in Part 6. The server is already in your list, so just double-click it.

### TV remote buttons while RokuCraft is open

| Button | What it does |
|---|---|
| **✱ (star)** | **Saves the world right now.** Press this before you turn the TV off. |
| **Back** | Does nothing, on purpose, so you can't close the server by accident. |
| **Home** | **Stops the server.** Everyone gets kicked out. The world saves first. |

### Saving: please read

* The world **saves by itself every 5 minutes**, and also when you press ✱ or type `/save`.
* **Before turning off the TV, press ✱** and wait a couple of seconds.
* The TV has very little permanent storage. If you change a **lot** of blocks (thousands), only the area
  **closest to spawn** is guaranteed to survive the TV being unplugged or restarted. If that happens, the chat warns you
  with "durable copy holds N of M chunks". **Build your important stuff near spawn.**

### Stop the TV from turning itself off

Some Roku TVs switch off after a few hours if nobody presses a button, and that would stop your server. On the TV:

* **Settings → System → Power → Auto power savings** → turn it **off** (the names can differ a little between TVs).
* **Settings → System → Time → Sleep timer** → **Off**.

---

## Part 8: Chat commands

Press **T** in Minecraft to open chat, type a command, and press **Enter**.

| Command | What it does | Example |
|---|---|---|
| `/help` | Shows the list of commands | `/help` |
| `/gamemode <mode>` | Changes mode: `survival`, `creative`, `adventure`, `spectator` | `/gamemode creative` |
| `/gamemode <mode> <player>` | Changes another player's mode | `/gamemode survival Steve` |
| `/time set <when>` | `day`, `noon`, `night`, `midnight`, or a number 0–23999 | `/time set day` |
| `/time` | Shows the current time | `/time` |
| `/weather <clear or rain>` | Stops or starts rain | `/weather clear` |
| `/tp <x> <y> <z>` | Teleports you to coordinates | `/tp 0 100 0` |
| `/tp <player>` | Teleports you to another player | `/tp Alex` |
| `/give <item> [amount]` | Gives you an item (use the Minecraft ID name) | `/give diamond 64` |
| `/spawn` | Takes you back to spawn | `/spawn` |
| `/setspawn` | Makes where you're standing the new spawn | `/setspawn` |
| `/save` | Saves the world now | `/save` |
| `/kill` | Kills yourself (useful if you're stuck) | `/kill` |
| `/clear` | **Deletes everything** in your inventory | `/clear` |
| `/list` | Shows who's online | `/list` |
| `/seed` | Shows the world seed | `/seed` |
| `/stats` | Shows server speed (TPS) and other numbers | `/stats` |

Item names for `/give` use underscores, e.g. `oak_planks`, `iron_pickaxe`, `cooked_beef`, `redstone_torch`.

> ⚠️ **Everyone on the server can use every command.** Only play with people you trust.

---

## Part 9: Make it faster or change settings (optional, a bit more advanced)

The settings are in a file called **`config.json`** inside the app.
To change them you edit the file, recompress the folder, and reinstall it.

### Step 1: Get the project files
1. Go to **https://github.com/isnotbadatgorillatag/ROKUCRAFT-**
2. Click the green **Code** button → **Download ZIP**.
3. Find the downloaded file, right-click it → **Extract All…** → **Extract**.
4. Open the extracted folder, then the **`roku`** folder inside it.

### Step 2: Edit the settings
1. Right-click **`config.json`** → **Open with** → **Notepad**.
2. Change the numbers you want (see the table below).
   * Only change the values, the part after the `:`.
   * Keep the commas and quote marks exactly as they are.
3. Click **File → Save**.

**For less lag and faster chunk loading:**

| Setting | Normal | Try this | What it does |
|---|---|---|---|
| `"viewDistance"` | `4` | `3` | How far you can see. 3 = much less work for the TV. |
| `"simulationDistance"` | `4` | `3` | How far away mobs keep moving. |
| `"chunksPerTickPerPlayer"` | `3` | `2` | Fewer world pieces sent at once, so less stutter. |
| `"maxHostileMobs"` | `10` | `5` | Fewer zombies and spiders. |
| `"maxPassiveMobs"` | `12` | `6` | Fewer animals. |

**Other settings you might like:**

| Setting | What it does | Values |
|---|---|---|
| `"motd"` | The message shown in the server list | any text in quotes |
| `"maxPlayers"` | Most players at once | `1` to `4` |
| `"defaultGamemode"` | Mode for new players | `"survival"` or `"creative"` |
| `"difficulty"` | How hard | `0` peaceful, `1` easy, `2` normal, `3` hard |
| `"keepInventory"` | Keep items when you die | `true` or `false` |
| `"pvp"` | Players can hurt each other | `true` or `false` |
| `"spawnMobs"` | Mobs appear | `true` or `false` |
| `"seed"` | A different world | any number. ⚠️ This throws away your old world. |

### Step 3: Make a new zip the TV can install

**Windows:**
1. Open the **`roku`** folder. You should see `manifest`, `config.json`, and folders called `source`, `components`, `data` and `images`.
2. Press **Ctrl + A** to select **everything inside** the `roku` folder.
   * ⚠️ Select the things **inside** the folder, **not** the `roku` folder itself. This is the #1 mistake.
3. Right-click one of the selected files → **Send to** → **Compressed (zipped) folder**
   (Windows 11: right-click → **Compress to ZIP file**).
4. A new zip file appears. Rename it to `rokucraft.zip` if you like.

**Mac:** open the `roku` folder, press **Cmd + A**, right-click → **Compress Items**.

### Step 4: Install it
Do **Part 4** again with your new zip file. On the TV, click **Replace** or **Install**.

> 🔧 If you have Python installed, there's an easier way. In the project folder, run `python tools/package.py`.
> It checks the code and writes `out/rokucraft.zip` for you.

---

## Part 10: Something went wrong? (Troubleshooting)

| Problem | Fix |
|---|---|
| The Developer Mode screen never appears | Press the buttons more slowly, starting from the Home screen. Press Home **3 times**, not 2 or 4. |
| The browser can't open `http://<TV-IP>` | Check the TV is on, check you typed `http://` and the right numbers, and check the computer is on the same Wi-Fi as the TV. |
| Login box keeps coming back | Username is `rokudev` (all lowercase). Password is the one you made in Part 2. Forgot it? Do Part 2 again to set a new one. |
| Install page says "manifest" error or "install failure" | You uploaded the wrong zip. Use the link in Part 3, or in Part 9 zip the things **inside** `roku`, not the folder. |
| Server shows a red ✖ or "Can't connect to server" in Minecraft | Is RokuCraft open on the TV? Is the IP correct (check the TV screen)? Are both on the **same** network? **Guest Wi-Fi** often blocks this, so use your main Wi-Fi. |
| "Outdated client" or "Outdated server" | You're not on **1.21.1**. Do Part 5. |
| "Server is full" | 4 players are already on (or whatever `maxPlayers` is). |
| "You are already connected / name taken" | Someone is already using that Minecraft name on the server. |
| The world loads in slowly | That's normal. Walk slower, and try the "less lag" settings in Part 9. |
| It's laggy or "TPS" is below 20 | Fewer players, lower `viewDistance` (Part 9), fewer mobs. |
| My builds disappeared after unplugging the TV | The TV only has a little permanent storage (see "Saving" in Part 7). Build near spawn and press ✱ before turning off. |
| The TV's IP address changed | Routers sometimes give the TV a new number. Check Part 1 again and edit the server in Minecraft. To stop this, set a "DHCP reservation" for the TV in your router settings. |
| RokuCraft disappeared from the TV | Only one developer app can be installed at a time, and Developer Mode can be reset by a factory reset. Do Part 2 (if needed) and Part 4 again. |
| The app crashes or closes | See "For helpers" below and send the error text to whoever is helping you. |

### For helpers: seeing the TV's error messages

Roku shows the app's error output on network port **8085**.

* **Windows:** first turn on the Telnet client once (**Control Panel → Programs → Turn Windows features on or off →
  tick Telnet Client → OK**). Then open **PowerShell** and run:
  ```
  telnet 192.168.1.57 8085
  ```
* **Mac/Linux:** run `nc 192.168.1.57 8085` in Terminal.

Use your own TV's IP. Keep that window open while you reproduce the problem, then copy the text that appears.

---

## Safety notes (please read)

* **Anyone who joins can use any name**, including yours, and every player can use every command.
  Only let people you trust join.
* **Keep it on your home network.** Don't set up "port forwarding" for port 25565 on your router.
  That would open the server to the whole internet, and it has no login protection.
* This is a fan project. It is **not** made by or connected to Mojang or Microsoft.
