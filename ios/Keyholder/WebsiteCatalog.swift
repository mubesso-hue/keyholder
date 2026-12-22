import Foundation

/// Keyholder's own list of websites people block most, in English and French.
/// It ships inside the app: searching it sends nothing anywhere. No adult
/// sites: the app is rated 4+, and anyone can still type an address.
enum WebsiteCatalog {
    struct Entry {
        let site: BlockedWebsite
        /// Folded name, and extra words people may search for.
        let keys: [String]

        init(_ id: String, _ name: String, _ domains: [String], words: [String] = []) {
            site = BlockedWebsite(id: id, name: name, domains: domains)
            let folded = ([name] + words).map(WebsiteCatalog.fold)
            // "l equipe" is found by "le" and by "lequipe" too.
            keys = folded + folded.map { $0.replacingOccurrences(of: " ", with: "") }
        }
    }

    /// Shown as one-tap chips before anything is typed.
    static let popularIDs = ["instagram", "tiktok", "youtube", "facebook", "x", "reddit", "snapchat", "netflix", "twitch", "pinterest"]

    static var popular: [BlockedWebsite] {
        popularIDs.compactMap { id in entries.first { $0.site.id == id }?.site }
    }

    /// Up to `limit` sites for what's typed: names and words that start with
    /// it first, then addresses that do.
    static func search(_ query: String, limit: Int = 10) -> [BlockedWebsite] {
        let q = fold(query)
        guard !q.isEmpty else { return [] }
        let squashed = q.replacingOccurrences(of: " ", with: "")
        let address = BlockedWebsite.address(from: query)
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
        var first: [BlockedWebsite] = [], second: [BlockedWebsite] = []
        for entry in entries {
            if entry.keys.contains(where: { key in
                key.hasPrefix(q) || key.hasPrefix(squashed) || key.split(separator: " ").contains { $0.hasPrefix(q) }
            }) {
                first.append(entry.site)
            } else if entry.site.domains.contains(where: { d in
                d.hasPrefix(typed) || d.hasPrefix("www." + typed) || (address.map { d == $0 } ?? false)
            }) {
                second.append(entry.site)
            }
        }
        return Array((first + second).prefix(limit))
    }

    /// The listed site an address belongs to, if any.
    static func site(for address: String) -> BlockedWebsite? {
        entries.first { $0.site.domains.contains(address) || $0.site.domains.contains("www." + address) }?.site
    }

    /// Lowercased, accents and punctuation gone: "L’Équipe" → "l equipe".
    static func fold(_ s: String) -> String {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let mapped = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "." ? Character($0) : " " }
        return String(mapped).split(separator: " ").joined(separator: " ")
    }

    static let entries: [Entry] = [
        Entry("instagram", "Instagram", ["instagram.com", "www.instagram.com"], words: ["insta", "ig"]),
        Entry("tiktok", "TikTok", ["tiktok.com", "www.tiktok.com", "m.tiktok.com"]),
        Entry("youtube", "YouTube", ["youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be"], words: ["yt"]),
        Entry("facebook", "Facebook", ["facebook.com", "www.facebook.com", "m.facebook.com", "fb.com"], words: ["fb", "meta"]),
        Entry("x", "X (Twitter)", ["x.com", "www.x.com", "twitter.com", "mobile.twitter.com"], words: ["twitter"]),
        Entry("reddit", "Reddit", ["reddit.com", "www.reddit.com", "old.reddit.com"]),
        Entry("snapchat", "Snapchat", ["snapchat.com", "www.snapchat.com"], words: ["snap"]),
        Entry("netflix", "Netflix", ["netflix.com", "www.netflix.com"]),
        Entry("twitch", "Twitch", ["twitch.tv", "www.twitch.tv", "m.twitch.tv"]),
        Entry("pinterest", "Pinterest", ["pinterest.com", "www.pinterest.com", "pinterest.fr"]),
        Entry("threads", "Threads", ["threads.net", "www.threads.net", "threads.com"]),
        Entry("linkedin", "LinkedIn", ["linkedin.com", "www.linkedin.com"]),
        Entry("tumblr", "Tumblr", ["tumblr.com", "www.tumblr.com"]),
        Entry("bluesky", "Bluesky", ["bsky.app", "www.bsky.app"]),
        Entry("mastodon", "Mastodon", ["mastodon.social", "www.mastodon.social"]),
        Entry("discord", "Discord", ["discord.com", "www.discord.com"]),
        Entry("telegram", "Telegram Web", ["web.telegram.org"], words: ["telegram"]),
        Entry("whatsapp", "WhatsApp Web", ["web.whatsapp.com"], words: ["whatsapp"]),
        Entry("messenger", "Messenger", ["messenger.com", "www.messenger.com"]),
        Entry("quora", "Quora", ["quora.com", "www.quora.com"]),
        Entry("9gag", "9GAG", ["9gag.com", "www.9gag.com"], words: ["gag"]),
        Entry("imgur", "Imgur", ["imgur.com", "www.imgur.com"]),
        Entry("vk", "VK", ["vk.com", "www.vk.com"]),
        Entry("kick", "Kick", ["kick.com", "www.kick.com"]),
        Entry("bereal", "BeReal", ["bereal.com", "www.bereal.com", "bere.al"]),
        Entry("tinder", "Tinder", ["tinder.com", "www.tinder.com"], words: ["dating", "rencontre"]),
        Entry("bumble", "Bumble", ["bumble.com", "www.bumble.com"], words: ["dating", "rencontre"]),
        Entry("hinge", "Hinge", ["hinge.co", "www.hinge.co"], words: ["dating", "rencontre"]),
        Entry("happn", "Happn", ["happn.com", "www.happn.com"], words: ["dating", "rencontre"]),
        Entry("meetic", "Meetic", ["meetic.fr", "www.meetic.fr"], words: ["dating", "rencontre"]),
        Entry("okcupid", "OkCupid", ["okcupid.com", "www.okcupid.com"], words: ["dating", "rencontre"]),
        Entry("grindr", "Grindr", ["grindr.com", "www.grindr.com"], words: ["dating", "rencontre"]),
        Entry("match", "Match", ["match.com", "www.match.com"], words: ["dating", "rencontre"]),
        Entry("primevideo", "Prime Video", ["primevideo.com", "www.primevideo.com"], words: ["amazon"]),
        Entry("disneyplus", "Disney+", ["disneyplus.com", "www.disneyplus.com"], words: ["disney"]),
        Entry("max", "Max", ["max.com", "www.max.com", "hbomax.com"], words: ["hbo"]),
        Entry("hulu", "Hulu", ["hulu.com", "www.hulu.com"]),
        Entry("appletv", "Apple TV+", ["tv.apple.com"], words: ["apple tv"]),
        Entry("paramountplus", "Paramount+", ["paramountplus.com", "www.paramountplus.com"], words: ["paramount"]),
        Entry("peacock", "Peacock", ["peacocktv.com", "www.peacocktv.com"]),
        Entry("crunchyroll", "Crunchyroll", ["crunchyroll.com", "www.crunchyroll.com"], words: ["anime"]),
        Entry("dailymotion", "Dailymotion", ["dailymotion.com", "www.dailymotion.com"]),
        Entry("vimeo", "Vimeo", ["vimeo.com", "www.vimeo.com"]),
        Entry("rumble", "Rumble", ["rumble.com", "www.rumble.com"]),
        Entry("canalplus", "Canal+", ["canalplus.com", "www.canalplus.com"], words: ["canal"]),
        Entry("francetv", "france.tv", ["france.tv", "www.france.tv"], words: ["france television"]),
        Entry("tf1", "TF1+", ["tf1.fr", "www.tf1.fr"], words: ["tf1"]),
        Entry("m6", "M6+", ["m6.fr", "www.m6.fr", "6play.fr"], words: ["m6", "6play"]),
        Entry("arte", "Arte", ["arte.tv", "www.arte.tv"]),
        Entry("molotov", "Molotov", ["molotov.tv", "www.molotov.tv"]),
        Entry("spotify", "Spotify", ["spotify.com", "www.spotify.com", "open.spotify.com"]),
        Entry("deezer", "Deezer", ["deezer.com", "www.deezer.com"]),
        Entry("soundcloud", "SoundCloud", ["soundcloud.com", "www.soundcloud.com"]),
        Entry("cnn", "CNN", ["cnn.com", "www.cnn.com"], words: ["news"]),
        Entry("bbc", "BBC", ["bbc.com", "www.bbc.com", "bbc.co.uk"], words: ["news"]),
        Entry("nytimes", "The New York Times", ["nytimes.com", "www.nytimes.com"], words: ["nyt", "news"]),
        Entry("guardian", "The Guardian", ["theguardian.com", "www.theguardian.com"], words: ["news"]),
        Entry("foxnews", "Fox News", ["foxnews.com", "www.foxnews.com"], words: ["news"]),
        Entry("washingtonpost", "The Washington Post", ["washingtonpost.com", "www.washingtonpost.com"], words: ["news"]),
        Entry("nbcnews", "NBC News", ["nbcnews.com", "www.nbcnews.com"], words: ["news"]),
        Entry("reuters", "Reuters", ["reuters.com", "www.reuters.com"], words: ["news"]),
        Entry("bloomberg", "Bloomberg", ["bloomberg.com", "www.bloomberg.com"], words: ["news"]),
        Entry("dailymail", "Daily Mail", ["dailymail.co.uk", "www.dailymail.co.uk"], words: ["news"]),
        Entry("yahoo", "Yahoo", ["yahoo.com", "www.yahoo.com"], words: ["news"]),
        Entry("googlenews", "Google News", ["news.google.com"], words: ["news", "actualités"]),
        Entry("huffpost", "HuffPost", ["huffpost.com", "www.huffpost.com", "huffingtonpost.fr"], words: ["news"]),
        Entry("buzzfeed", "BuzzFeed", ["buzzfeed.com", "www.buzzfeed.com"]),
        Entry("medium", "Medium", ["medium.com", "www.medium.com"]),
        Entry("substack", "Substack", ["substack.com", "www.substack.com"]),
        Entry("hackernews", "Hacker News", ["news.ycombinator.com"], words: ["ycombinator"]),
        Entry("lemonde", "Le Monde", ["lemonde.fr", "www.lemonde.fr"], words: ["actualités", "news"]),
        Entry("lefigaro", "Le Figaro", ["lefigaro.fr", "www.lefigaro.fr"], words: ["actualités", "news"]),
        Entry("liberation", "Libération", ["liberation.fr", "www.liberation.fr"], words: ["actualités", "news"]),
        Entry("20minutes", "20 Minutes", ["20minutes.fr", "www.20minutes.fr"], words: ["vingt", "actualités"]),
        Entry("bfmtv", "BFMTV", ["bfmtv.com", "www.bfmtv.com"], words: ["bfm", "actualités"]),
        Entry("franceinfo", "franceinfo", ["francetvinfo.fr", "www.francetvinfo.fr"], words: ["actualités", "news"]),
        Entry("leparisien", "Le Parisien", ["leparisien.fr", "www.leparisien.fr"], words: ["actualités", "news"]),
        Entry("ouestfrance", "Ouest-France", ["ouest-france.fr", "www.ouest-france.fr"], words: ["actualités", "news"]),
        Entry("mediapart", "Mediapart", ["mediapart.fr", "www.mediapart.fr"], words: ["actualités"]),
        Entry("lesechos", "Les Échos", ["lesechos.fr", "www.lesechos.fr"], words: ["actualités"]),
        Entry("lexpress", "L’Express", ["lexpress.fr", "www.lexpress.fr"], words: ["actualités"]),
        Entry("lepoint", "Le Point", ["lepoint.fr", "www.lepoint.fr"], words: ["actualités"]),
        Entry("konbini", "Konbini", ["konbini.com", "www.konbini.com"]),
        Entry("allocine", "AlloCiné", ["allocine.fr", "www.allocine.fr"], words: ["cinéma"]),
        Entry("imdb", "IMDb", ["imdb.com", "www.imdb.com", "m.imdb.com"], words: ["movies"]),
        Entry("letterboxd", "Letterboxd", ["letterboxd.com", "www.letterboxd.com"], words: ["movies"]),
        Entry("fandom", "Fandom", ["fandom.com", "www.fandom.com"], words: ["wiki"]),
        Entry("wikipedia", "Wikipedia", ["wikipedia.org", "www.wikipedia.org", "en.wikipedia.org", "fr.wikipedia.org"], words: ["wiki", "wikipédia"]),
        Entry("wattpad", "Wattpad", ["wattpad.com", "www.wattpad.com"]),
        Entry("webtoon", "Webtoon", ["webtoons.com", "www.webtoons.com"]),
        Entry("goodreads", "Goodreads", ["goodreads.com", "www.goodreads.com"]),
        Entry("espn", "ESPN", ["espn.com", "www.espn.com"], words: ["sport"]),
        Entry("lequipe", "L’Équipe", ["lequipe.fr", "www.lequipe.fr"], words: ["sport", "foot"]),
        Entry("eurosport", "Eurosport", ["eurosport.fr", "www.eurosport.fr", "eurosport.com"], words: ["sport"]),
        Entry("footmercato", "Foot Mercato", ["footmercato.net", "www.footmercato.net"], words: ["foot", "football"]),
        Entry("rmcsport", "RMC Sport", ["rmcsport.bfmtv.com"], words: ["sport", "rmc"]),
        Entry("skysports", "Sky Sports", ["skysports.com", "www.skysports.com"], words: ["sport"]),
        Entry("amazon", "Amazon", ["amazon.com", "www.amazon.com", "amazon.fr", "www.amazon.fr"]),
        Entry("ebay", "eBay", ["ebay.com", "www.ebay.com", "ebay.fr", "www.ebay.fr"]),
        Entry("aliexpress", "AliExpress", ["aliexpress.com", "www.aliexpress.com", "fr.aliexpress.com"], words: ["ali"]),
        Entry("temu", "Temu", ["temu.com", "www.temu.com"]),
        Entry("shein", "Shein", ["shein.com", "www.shein.com", "fr.shein.com"]),
        Entry("etsy", "Etsy", ["etsy.com", "www.etsy.com"]),
        Entry("vinted", "Vinted", ["vinted.fr", "www.vinted.fr", "vinted.com"]),
        Entry("leboncoin", "Leboncoin", ["leboncoin.fr", "www.leboncoin.fr"], words: ["bon coin"]),
        Entry("cdiscount", "Cdiscount", ["cdiscount.com", "www.cdiscount.com"]),
        Entry("fnac", "Fnac", ["fnac.com", "www.fnac.com"]),
        Entry("zalando", "Zalando", ["zalando.fr", "www.zalando.fr", "zalando.com"]),
        Entry("wish", "Wish", ["wish.com", "www.wish.com"]),
        Entry("walmart", "Walmart", ["walmart.com", "www.walmart.com"]),
        Entry("target", "Target", ["target.com", "www.target.com"]),
        Entry("bestbuy", "Best Buy", ["bestbuy.com", "www.bestbuy.com"]),
        Entry("asos", "ASOS", ["asos.com", "www.asos.com"]),
        Entry("zara", "Zara", ["zara.com", "www.zara.com"]),
        Entry("hm", "H&M", ["hm.com", "www.hm.com"], words: ["h et m", "hennes"]),
        Entry("sephora", "Sephora", ["sephora.com", "www.sephora.com", "sephora.fr", "www.sephora.fr"]),
        Entry("nike", "Nike", ["nike.com", "www.nike.com"]),
        Entry("backmarket", "Back Market", ["backmarket.fr", "www.backmarket.fr", "backmarket.com"]),
        Entry("veepee", "Veepee", ["veepee.fr", "www.veepee.fr"], words: ["vente privée"]),
        Entry("darty", "Darty", ["darty.com", "www.darty.com"]),
        Entry("boulanger", "Boulanger", ["boulanger.com", "www.boulanger.com"]),
        Entry("ikea", "IKEA", ["ikea.com", "www.ikea.com"]),
        Entry("ubereats", "Uber Eats", ["ubereats.com", "www.ubereats.com"], words: ["uber", "food"]),
        Entry("deliveroo", "Deliveroo", ["deliveroo.fr", "www.deliveroo.fr", "deliveroo.co.uk"], words: ["food"]),
        Entry("doordash", "DoorDash", ["doordash.com", "www.doordash.com"], words: ["food"]),
        Entry("craigslist", "Craigslist", ["craigslist.org", "www.craigslist.org"]),
        Entry("zillow", "Zillow", ["zillow.com", "www.zillow.com"], words: ["houses"]),
        Entry("seloger", "SeLoger", ["seloger.com", "www.seloger.com"], words: ["immobilier"]),
        Entry("roblox", "Roblox", ["roblox.com", "www.roblox.com"], words: ["games", "jeux"]),
        Entry("steam", "Steam", ["store.steampowered.com", "steamcommunity.com", "steampowered.com"], words: ["games", "jeux"]),
        Entry("epicgames", "Epic Games", ["epicgames.com", "www.epicgames.com"], words: ["games", "jeux", "fortnite"]),
        Entry("chess", "Chess.com", ["chess.com", "www.chess.com"], words: ["échecs", "games"]),
        Entry("lichess", "Lichess", ["lichess.org", "www.lichess.org"], words: ["échecs", "chess"]),
        Entry("poki", "Poki", ["poki.com", "www.poki.com"], words: ["games", "jeux"]),
        Entry("crazygames", "CrazyGames", ["crazygames.com", "www.crazygames.com"], words: ["games", "jeux"]),
        Entry("miniclip", "Miniclip", ["miniclip.com", "www.miniclip.com"], words: ["games", "jeux"]),
        Entry("itch", "itch.io", ["itch.io", "www.itch.io"], words: ["games", "jeux"]),
        Entry("minecraft", "Minecraft", ["minecraft.net", "www.minecraft.net"], words: ["games", "jeux"]),
        Entry("leagueoflegends", "League of Legends", ["leagueoflegends.com", "www.leagueoflegends.com"], words: ["lol", "games", "jeux"]),
        Entry("ign", "IGN", ["ign.com", "www.ign.com"], words: ["games", "jeux"]),
        Entry("jeuxvideo", "Jeuxvideo.com", ["jeuxvideo.com", "www.jeuxvideo.com"], words: ["jv", "jeux"]),
        Entry("kotaku", "Kotaku", ["kotaku.com", "www.kotaku.com"], words: ["games"]),
        Entry("betclic", "Betclic", ["betclic.fr", "www.betclic.fr"], words: ["paris", "betting"]),
        Entry("winamax", "Winamax", ["winamax.fr", "www.winamax.fr"], words: ["paris", "poker", "betting"]),
        Entry("unibet", "Unibet", ["unibet.fr", "www.unibet.fr", "unibet.com"], words: ["paris", "betting"]),
        Entry("pmu", "PMU", ["pmu.fr", "www.pmu.fr"], words: ["paris", "courses", "betting"]),
        Entry("parionssport", "Parions Sport", ["enligne.parionssport.fdj.fr", "fdj.fr"], words: ["fdj", "paris", "loto"]),
        Entry("pokerstars", "PokerStars", ["pokerstars.com", "www.pokerstars.com", "pokerstars.fr"], words: ["poker"]),
        Entry("bet365", "bet365", ["bet365.com", "www.bet365.com"], words: ["betting"]),
        Entry("draftkings", "DraftKings", ["draftkings.com", "www.draftkings.com"], words: ["betting"]),
        Entry("fanduel", "FanDuel", ["fanduel.com", "www.fanduel.com"], words: ["betting"]),
        Entry("stake", "Stake", ["stake.com", "www.stake.com"], words: ["betting", "casino"]),
        Entry("binance", "Binance", ["binance.com", "www.binance.com"], words: ["crypto"]),
        Entry("coinbase", "Coinbase", ["coinbase.com", "www.coinbase.com"], words: ["crypto"]),
        Entry("robinhood", "Robinhood", ["robinhood.com", "www.robinhood.com"], words: ["trading", "stocks"]),
        Entry("etoro", "eToro", ["etoro.com", "www.etoro.com"], words: ["trading", "crypto"]),
        Entry("chatgpt", "ChatGPT", ["chatgpt.com", "www.chatgpt.com", "chat.openai.com"], words: ["openai", "ai"]),
        Entry("gmail", "Gmail", ["mail.google.com"], words: ["email", "mail"]),
        Entry("outlook", "Outlook", ["outlook.live.com", "outlook.com"], words: ["email", "mail", "hotmail"]),
    ]
}
