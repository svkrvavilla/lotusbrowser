// ========================================================
// LOTUS SHIELDS: DEFAULT BUNDLED MAINTAINED FILTER RULES
// ========================================================
// High-grade curated filter list covering dominant ad networks,
// invasive tracking beacons, telemetry, and ad display units.
// Bundled for instant, offline zero-delay startup protection.
// ========================================================

import Foundation

public enum LotusShieldsDefaultRules {
    public static let filterVersion = "LotusShields-Maintained-2026.10"
    
    public static let rawRules: String = """
    ! --------------------------------------------------
    ! Lotus Shields Maintained Core Filters (v2.0)
    ! --------------------------------------------------
    
    ! --- Core Advertising Networks & Exchanges ---
    ||doubleclick.net^
    ||googleadservices.com^
    ||googlesyndication.com^
    ||adservice.google.com^
    ||pagead2.googlesyndication.com^
    ||tpc.googlesyndication.com^
    ||adnxs.com^
    ||criteo.com^
    ||criteo.net^
    ||taboola.com^
    ||outbrain.com^
    ||rubiconproject.com^
    ||pubmatic.com^
    ||openx.net^
    ||casalemedia.com^
    ||advertising.com^
    ||adroll.com^
    ||smartadserver.com^
    ||popads.net^
    ||popcash.net^
    ||propellerads.com^
    ||adsterra.com^
    ||clickadu.com^
    ||exoclick.com^
    ||syndication.exoclick.com^
    ||trafficjunky.com^
    ||juicyads.com^
    ||magsrv.com^
    ||a.magsrv.com^
    ||s.magsrv.com^
    ||syndication.magsrv.com^
    ||creative.magsrv.com^
    ||zeroredirect.com^
    ||ad-delivery.net^
    ||trafficfactory.biz^
    ||plugrush.com^
    ||tsyndicate.com^
    ||etahub.com^
    ||realsrv.com^
    ||ptgncdn.com^
    ||rtmark.net^
    ||wpmob.com^
    ||ero-advertising.com^
    ||adxpansion.com^
    ||bngpt.com^
    ||bongacams.com^
    ||bongacash.com^
    ||camsoda.com^
    ||chaturbate.com^
    ||stripchat.com^
    ||livejasmin.com^
    
    ! --- Telemetry & Behavioral Trackers ---
    ||google-analytics.com^$script
    ||google-analytics.com/analytics.js
    ||google-analytics.com/gtag/js
    ||connect.facebook.net/*/fbevents.js
    ||connect.facebook.net/en_US/fbevents.js
    ||static.hotjar.com^
    ||clarity.ms^
    ||scorecardresearch.com^
    ||quantserve.com^
    
    ! --- Third-party Subresource Ad Patterns ---
    /adserver/*$third-party
    /ad-banner/*$third-party
    /popunder/*$third-party
    
    ! --- Essential Captcha & Auth Exceptions (Ignore Previous Rules) ---
    @@||google.com/recaptcha/*
    @@||gstatic.com/recaptcha/*
    @@||hcaptcha.com/*
    @@||challenges.cloudflare.com/*
    
    ! --- Cosmetic Ad Unit Display Rules ---
    ##.adsbygoogle
    ##ins.adsbygoogle
    ##[id^="google_ads_iframe"]
    ##[id^="div-gpt-ad"]
    ##iframe[src*="doubleclick.net"]
    ##iframe[src*="googlesyndication.com"]
    ##iframe[src*="magsrv"]
    ##iframe[src*="exoclick"]
    ##iframe[src*="trafficjunky"]
    ##iframe[src*="juicyads"]
    ##iframe[src*="popads"]
    ###taboola-below-article-thumbnails
    ##.trc_related_container
    ##.OUTBRAIN
    ##[data-ad-slot]
    ##[data-ad-client]
    ###a-ads
    ##.ad-banner
    ##.banner-ad
    ##div[class*='ad-container']
    ##.video-ad
    ##.ad-overlay
    ###movieplayer-box-adv
    ###deskadmiddle
    ###ifdeskadmiddle
    ###footadframe
    ###adstripe
    ###adinhead
    """
}
