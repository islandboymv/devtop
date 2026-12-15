// Made by scripts/mail-support.py from https://www.caniemail.com/api/data.json. Don't edit it by hand.
// Copyright (c) 2019 Rémi Parmentier, MIT licence: see THIRD_PARTY_NOTICES.md.

extension MailSupport {
    public static let updated = "2026-09-16"
    /// family|platform|name, in the order of the letters below.
    static let clientTable = """
    apple-mail|macos|Apple Mail
    apple-mail|ios|Apple Mail
    gmail|desktop-webmail|Gmail
    gmail|ios|Gmail
    gmail|android|Gmail
    gmail|mobile-webmail|Gmail
    orange|desktop-webmail|Orange
    orange|ios|Orange
    orange|android|Orange
    outlook|windows|Outlook
    outlook|windows-mail|Outlook
    outlook|macos|Outlook
    outlook|outlook-com|Outlook
    outlook|ios|Outlook
    outlook|android|Outlook
    yahoo|desktop-webmail|Yahoo! Mail
    yahoo|ios|Yahoo! Mail
    yahoo|android|Yahoo! Mail
    aol|desktop-webmail|AOL
    aol|ios|AOL
    aol|android|AOL
    samsung-email|android|Samsung Email
    sfr|desktop-webmail|SFR
    sfr|ios|SFR
    sfr|android|SFR
    thunderbird|macos|Mozilla Thunderbird
    protonmail|desktop-webmail|ProtonMail
    protonmail|ios|ProtonMail
    protonmail|android|ProtonMail
    hey|desktop-webmail|HEY
    mail-ru|desktop-webmail|Mail.ru
    fastmail|desktop-webmail|Fastmail
    laposte|desktop-webmail|LaPoste.net
    gmx|desktop-webmail|GMX
    gmx|ios|GMX
    gmx|android|GMX
    web-de|desktop-webmail|WEB.DE
    web-de|ios|WEB.DE
    web-de|android|WEB.DE
    ionos-1and1|desktop-webmail|1&1
    ionos-1and1|android|1&1
    """
    /// slug|name|support
    static let featureTable = """
    amp|AMP for Email|nnyyynnnnnnnnnnyyynnnnnnnnnnnnynnnnnnnnnn
    bimi|BIMI|yyyyynnnnnnnnnnyyynnnnnnnnnnnnnyyn-------
    css-accent-color|accent-color|yynnnnnnnnnnnnnnnnnnnyynn-nnnyyn---------
    css-align-items|align-items|yynnnnnnnnnyyyynnnnnnyyyyyyyyyyyynyynyyyy
    css-animation|animation|yynnnnnnnnnnnnnnnnnnnyannnnnnynyanyynyyay
    css-aspect-ratio|aspect-ratio|yynnnnnnnnnnnnnnnnnnnnyyynyyyyynynyynyyyy
    css-at-font-face|@font-face|yynnnnnnnannnnnnnnnnnynnnynnyynnnnynnynyn
    css-at-import|@import|yynnnnnnnyynnnnnnnnnnnnnnnnnyynnnnynnynyn
    css-at-keyframes|@keyframes|yynnnnnnnnnnnnnynnynnynnnynnnynynnyynyyay
    css-at-media|@media|yyaaanyyynnaaaaaaaaaaannnnaayyaynyyyyyyyy
    css-at-media-device-pixel-ratio|@media (-webkit-device-pixel-ratio)|yynnnnyyynnyyyynnnnnnynnnnnnyynynnyynyyyy
    css-at-media-hover|@media (hover), @media (any-hover)|yynnnn---nnyyyynnnnnnynnn-yyy-n-n--------
    css-at-media-orientation|@media (orientation)|yaynynyyynnyyyynnnnnnynnnnnnnyyynyyyyyyyy
    css-at-media-prefers-color-scheme|@media (prefers-color-scheme)|yynnnnyyynnyyyynnnnnnynnnnnnnnnynnyynyyyy
    css-at-media-prefers-reduced-motion|@media (prefers-reduced-motion)|yynnnnyyynnyyyynnnnnnyynnnaaaynnnnyynyyyy
    css-at-supports|@supports|yynnnnyyynnnnnnyyyyyyynnnnnnyynnnnyynyyyy
    css-backdrop-filter|backdrop-filter|yynnnn-n-nnynnnnnnnnnyyyy-yyy-y--n--n----
    css-background|background|yyyyyyaaaaayyyyaaaaaayyyyyyyyyyyyayyayyyy
    css-background-blend-mode|background-blend-mode|yyyaannnnnnyyyynnnnnnyyyyyyyyyyyynyynyyyy
    css-background-clip|background-clip|yyyaannnnnnyyyynnnnnnyyyyyyyyyyyynyynyyyy
    css-background-color|background-color|yyyyyyaaayyyyyyyyyyyyyyyyyyyyyyyyayyayyyy
    css-background-image|background-image|yyyyyyyyynnyyyyaaaaaayyyyyyyyyyyyayyayyyy
    css-background-origin|background-origin|yyyaannnnnnyyyynnnnnnyyyyyyyyyyyynyynyyyy
    css-background-position|background-position|yyyyyyyyynnyyyyyyyyyyyyyyyyyyyyyyayyayyyy
    css-background-repeat|background-repeat|yyyyyyyyynnyyyyyyyyyyyyyyyyyyyyyyayyayyyy
    css-background-size|background-size|yyyaannnnnnyyyyyyyyyyyyyyyyyyyyyynyynyyyy
    css-block-inline-size|block-size & inline-size|yynnnnnn-nnnnnnnnnnnnyyy-yyyyyyyynyynyyyy
    css-border|border|yyyyyyyyyaayyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-border-collapse|border-collapse|yyyyyy---yyyyyyyyyyyyyyyyyyyy-y--y--y----
    css-border-image|border-image|yynnnnnnnnnnnnnnnnnnnyyyyyyyyyyyynyynyyyy
    css-border-inline-block|border-inline & border-block|yynnnn---nnnnnnnnnnnnnyyy-yyy-y--nyynyyyy
    css-border-inline-block-individual|border-inline & border-block individual logical properties|yynnnn---nnnnnnnnnnnnayyy-yyy-y--nyynyyyy
    css-border-inline-block-longhand|border-inline & border-block longhand properties|yynnnn---nnnnnnnnnnnnyyyy-yyy-y--nyynyyyy
    css-border-radius|border-radius|yyyyyynnnnnyyyyaaaaaayyyyyyyyyyyynyynyyyy
    css-border-radius-logical|border-radius logical properties|yynnnn---nnnnnnnnnnnnnyyy-yyy-y----------
    css-border-spacing|border-spacing|yyyyyy---nnnyyyyyyyyyyyyyyyyy-y--y--y----
    css-box-shadow|box-shadow|yynaannnnnnyyyynnnnnnyyyyyyyyyyyynyynyyyy
    css-box-sizing|box-sizing|yyyyynnnnnnyyyynnnnnnyyyyyyyyyyyyyyyyyyyy
    css-caption-side|caption-side|yyyyyyyyynnyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-clear|clear|yyyya----nn-yyaaaaaaay----yyy-y--a--a----
    css-clip-path|clip-path|yynnnnnnnnnnnnnnnnnnnyyyyyyyyyayynyynyyyy
    css-color-scheme|color-scheme CSS property|yynnnn---n-nnnnnnnnnnyanyyynnnnn-n--n----
    css-column-count|column-count|yyyyynyyynnyyyynnnnnnyyyyyyyyyyyynyynyyyy
    css-column-layout-properties|css column properties|yyyyyy---nnyyyynnnnnnyyyyyyyyyyy---------
    css-comments|CSS comments|yyyyaannnyyyyyyyaayaayaaayyyy-a-an--n----
    css-conic-gradient|conic-gradient()|yynnnnnnnnnnnnnnnnnnnayyyyyyyyyyy--------
    css-cursor|cursor|annnnn-----nnnnana-------ya------any-----
    css-direction|direction|yyyyyayyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-display|display|yyyaayaaaaayyyyaaaaaayyyyyyyyyyayayyayyyy
    css-display-flex|display:flex|yyyaaynnnnnyyyyyyyyyyyyyyyyyyyyyynyynyyyy
    css-display-grid|display:grid|yyyaaynnnnnyyyyyyyyyyyyyyyyyyyyyynyynyyyy
    css-display-none|display:none|yyyyynyyyaayyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-empty-cells|empty-cells|yyyyy----nnyyyyynnynny----yyy-n----------
    css-filter|filter|yynnnnnnnnnnnnnnnnnnnyyyyyyyyyanynyynyyyy
    css-flex-direction|flex-direction:column|yynnnnnnnnnyyynnnnnnnyyyyyyyyyyyynyynyyyy
    css-flex-wrap|flex-wrap: wrap|yynnnnnnnnnyyyynnnnnnyyyyyyyyyyyynyynyyyy
    css-float|float|yyyaayyyynnyyyyaaaaaayyyyyyyyyyyyayyayyyy
    css-font|font shorthand|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-font-kerning|font-kerning|yyyyyy---n-yyyynnnn--yy--yyyy-n--n-------
    css-font-size|font-size|yyyyyy---aayyyyaaaaaaa---yyyy-y--a--a----
    css-font-size-adjust|font-size-adjust|yyyaay---nnyyyyaaa-------yyyy-y--ayya----
    css-font-stretch|font-stretch|yyyyny---n-yyynnnnnn-nyynyyy--y----------
    css-font-weight|font-weight|yyyyyyayyaayyyyaaaaaayyyyyyyyyyyyyyyyyyyy
    css-function-clamp|clamp()|yyyaaynnnnnnnnnnnnnnnayyyyyyyyynynyynyyyy
    css-function-light-dark|light-dark()|yynnnnnn-nnnnn-nn-nn-aaa-yay-aa-an-------
    css-function-max|max()|yyyaaynnnnnnnnnnnnnnnayyyyyyyyynynyynyyyy
    css-function-min|min()|yyyaaynnnnnnnnnnnnnnnayyyyyyyyynynyynyyyy
    css-gap|gap, column-gap, row-gap|yyaaannnnnnaaaannnnnnyyyyyyyyyyayn-------
    css-grid-template|grid-template-* properties|yynnnnnnnnnnnnnnnnnnnyyyyyyyyyynyn-------
    css-height|height property|yyyyyyyyyayyyyynnnnnnyyyyyyyyyyyyyyyyyyyy
    css-hyphenate-character|hyphenate-character|yynnnn---nnnnnnnnnnnny----yyy-a--n--n----
    css-hyphenate-limit-chars|hyphenate-limit-chars|nnnnnn---nnnnnnnnnnnnn---nyyy-y--n--n----
    css-hyphens|hyphens|yynnn----nnnnnnnnnn--yyyy-yyy-y----------
    css-important|!important keyword|yyaaaannnaayyyyaaaaaayyaayaaayyyynyynyyyy
    css-inert-attribute|inert|yynnnn---nnnnnnnnnnnny----ann------------
    css-inline-size|inline-size|nnnnnnnyynnnnnnnnnnnnyyyyyyyyyynynyynyyyy
    css-inset|inset|yynnnn---nnnnnnnnnnnnn---ynny-n--n--n----
    css-intrinsic-size|fit-content, min-content, max-content|yyyayynnnnnyyaannnnnnnyyyyyyyyyyy--------
    css-justify-content|justify-content|yynnnnnnnnnyyyynnnnnnyyyyyyyyyyyynyynyyyy
    css-left-right-top-bottom|left, right, top, bottom|yynnnnyyynnyyyynnnnnnayyyyyyyyayyyyyyyyyy
    css-letter-spacing|letter-spacing|yyyyyyyyyaayyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-line-height|line-height|yyyyyyyaaaayyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-linear-gradient|linear-gradient()|yyyyaynnnnnnnnnnnnnnnayyyyyyyyyyynyynyyyy
    css-list-style|list-style|yyaaaayyyaaayyyaaaaaayyyyyaynyyyyyyyyyyyy
    css-list-style-image|list-style-image|yynnnnnyynnnnnnnnnnnnyyyyynynyyyyyyyyyyyy
    css-list-style-position|list-style-position|yyyyyyyyynnyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-list-style-type|list-style-type|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-margin|margin|yyaaaayyyaaaaaaaaaaaayyyyyyyyyayyyyyyyyyy
    css-margin-block-start-end|margin-block-start & margin-block-end|yynnnn---nnnnnnnnnnnny----yyy-y--nyynyyyy
    css-margin-inline-block|margin-inline & margin-block|yynnnnyyynnnnnnnnnnnnnyyyyyyyyyyynyynyyyy
    css-margin-inline-start-end|margin-inline-start & margin-inline-end|yynnnn---nnnnnnnnnnnny----yyy-y--nyynyyyy
    css-mask-image|mask-image|yynnnn---nnynnnnnnnnny----aaa-y--n--n----
    css-max-block-size|max-block-size|yynnn----nnnnynnnnn--y----yyy-y----------
    css-max-height|max-height property|yyyyyyyyynnyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-max-inline-size|max-inline-size|yynnnn---nnnnnnnnnnnny----yyy-y--n--n----
    css-max-width|max-width|yyyyyyyyyaayyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-min-block-size|min-block-size|yynnnn---nnnnnnnnnnnny----yyy-y--n--n----
    css-min-height|min-height property|yyyyyyyyynnyyyyyyyyyyyynyyynyyyyyyyyyyyyy
    css-min-inline-size|min-inline-size|yynnnn---nnnnynnnnn--y----yyy-y----------
    css-min-width|min-width property|yyyyyyyyynnyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-mix-blend-mode|mix-blend-mode|yyyaannnnnnyyyynnnnnnyyyyyyyyyynynyynyyyy
    css-modern-color|lch(), oklch(), lab(), oklab()|yynnnn---n-nnnnnnnnnnn---nyynyyy---------
    css-nesting|CSS Nesting|aynnnnaa-nnnnnnnnnn--aan-yyaa-n----------
    css-object-fit|object-fit|yyyaannnnnnyyyynnnnnnyyyyyyyyyyyynyynyyyy
    css-object-position|object-position|yyyaannnnnnyyyynnnnnnyyyyyyyyyyyynyynyyyy
    css-opacity|opacity|yyyyynnnnnnyyyyyyynnnyyyyyyyyynyynyynyyyy
    css-orphans|orphans|yynnnn---nnyyyynnnnnny----yyy-y--n--n----
    css-outline|outline|yyyyyynnnnnyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-outline-offset|outline-offset|yynnnnnnnnnnnnnnnnnnnyyyyyyyyyyyyn-------
    css-overflow|overflow|aaaaaaayynnaaaaaaaaaaayyyyaaayayyaaaaaayy
    css-overflow-wrap|overflow-wrap|aannn----nnnnnnnnnn--y----yyy-y----------
    css-padding|padding|yyyyyyyyyaayyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-padding-block-start-end|padding-block-start & padding-block-end|yynnnn---nnnnnnnnnnnny----yyy-y--nyynyyyy
    css-padding-inline-block|padding-inline & padding-block|yynnnn---nnnnnnnnnnnnn----yyy-y--nyynyyyy
    css-padding-inline-start-end|padding-inline-start & padding-inline-end|yynnnn---nnnnnnnnnnnny----yyy-y--nyynyyyy
    css-position|position|aannnnaaannaanaaaaaaaaaaayyyyanaayyyyyyyy
    css-pseudo-class-active|:active|annnnnynynnaanyyyyynynnnnyyyyynynyyyyyyyy
    css-pseudo-class-checked|:checked|yynnnnnnnnnaaaayyyyyyynnnynnnnnynnynnynnn
    css-pseudo-class-default|:default|yynnnn---nnyayyyyyyyy----ynnn-y--nynn----
    css-pseudo-class-first-child|:first-child|yynnnnyyynnaayyyyyyyyynnnynnyynynyyyyyyyy
    css-pseudo-class-first-of-type|:first-of-type|yynnnnyyynnaayyyyyyyyynnnynnyynynnyynyyyy
    css-pseudo-class-focus|:focus|ynnnnnynynnaanyyyyynyynnnyyyyynynyynyynyn
    css-pseudo-class-focus-visible|:focus-visible|y-nnnn---n-aa-ay-yy-yy----yyy------------
    css-pseudo-class-focus-within|:focus-within|y-nnnn---n-an-ay-yy-yy----yyy------------
    css-pseudo-class-has|:has()|yynnnnynnnnnnnnnnnnnnynnnnyynynynnyynyyyy
    css-pseudo-class-hover|:hover|yyynanyyynnaanyyyyynyynnnyyyyynynnyynyyyy
    css-pseudo-class-lang|lang()|yynnnn---nnnnyynnnnnnyn---yyy-n-n--------
    css-pseudo-class-last-child|:last-child|yynnnnyyynnaayyyyyyyyynnnynnyynynyyyyyyyy
    css-pseudo-class-last-of-type|:last-of-type|yynnnnyyynnaayyyyyyyyynnnynnyynynnyynyyyy
    css-pseudo-class-link|:link|yynnnnyyyyyaayyyyyyyyynnnynnyynynyyyyyyyy
    css-pseudo-class-not|:not|yynnnnyyynnnnnnnnnnnnynnnynnyynynnyynyyyy
    css-pseudo-class-nth-child|:nth-child|yynnnnyyynnnnnnnnnnnnynnnynnyynynnyynyyyy
    css-pseudo-class-nth-last-child|:nth-last-child|yynnnnyyynnnnnnnnnnnnynnnynnyynynnyynyyyy
    css-pseudo-class-nth-last-of-type|:nth-last-of-type|yynnnnyyynnnnnnnnnnnnynnnynnnynynnyynyyyy
    css-pseudo-class-nth-of-type|:nth-of-type|yynnnnyyynnnnnnnnnnnnynnnynnnynynnyynyyyy
    css-pseudo-class-only-child|:only-child|yynnnnyyynnaayyyyyyyyynnnynnyynynyyyyyyyy
    css-pseudo-class-only-of-type|:only-of-type|yynnnnyyynnaayyyyyyyyynnnynnyynynyyyyyyyy
    css-pseudo-class-target|:target|nnnnnnnnynnaayyyyyynyynnnynnynnnnyynyynnn
    css-pseudo-class-visited|:visited|nnnnnnynnnnaayyyyyynynnnnynnnynynynnynnyn
    css-pseudo-element-after|::after|yynnnnnnnnnaaannnnnnnynnnynnyynynnyynyyyy
    css-pseudo-element-before|::before|yynnnnnnnnnaaannnnnnnynnnynnyynynnyynyyyy
    css-pseudo-element-first-letter|::first-letter|yynnnnyynnnaaanyyyyyyynnnynnyynynyyyyyyyy
    css-pseudo-element-first-line|::first-line|yynnnnyynnnaaanyyyyyyynnnynnyynynyyyyyyyy
    css-pseudo-element-marker|::marker|yynnnnyynnnnnnnyyyyyyynnnyyynynyn--------
    css-pseudo-element-placeholder|::placeholder|yynnnnnnnnnaaanyyyyyyynnnynnnnnynnynnynnn
    css-radial-gradient|radial-gradient()|yyyyayyyynnnnnnnnnnnnyyyyyyyyyyyynyynyyyy
    css-resize|resize|annnn--n-nnnnnnnnnnnny-n--ana-y--nn-nn---
    css-rgb|rgb()|yyaaaaaaaaayyyyaaaaaayyyyyyyyyyyyayyayyyy
    css-rgba|rgba()|yyaaaannnnnyyyyaaaaaayyyyyyyyyyyynyynyyyy
    css-scroll-snap|scroll-snap|yynnnnnnnnnnnnnnnnnnnyyyyyyyyyyny--------
    css-selector-adjacent-sibling|Adjacent sibling combinator|yyyaanyyynnyyyyyyyyyyyynnynnyyyyyayyayyyy
    css-selector-attribute|Attribute selector|yyaaanyyynnaaaaaaaaaayynnynnnyayynyynyyny
    css-selector-chaining|Chaining selectors|yyyaanyyynnynyyyyyyyyyynnynnyyyyyayyayyyy
    css-selector-child|Child combinator|yyyaannyynnyyyyyyyyyyyynnynnyyyyynyynyyyy
    css-selector-class|Class selector|yyyaanyyyyyyyyyyyyyyyyynnynnyyyyyyyyyyyyy
    css-selector-descendant|Descendant combinator|yyyaanyyyyyyyyyyyyyyyyynnynnyyyyyayyayyyy
    css-selector-general-sibling|General sibling combinator|yyyaanyyynnyyyyyyyyyyyynnynnyyyyynyynyyyy
    css-selector-grouping|Grouping selectors|yyyaanyyyyyyyyyyyyyyyyynnynnyyyyyayyayyyy
    css-selector-id|ID selector|yyyaanyyyyyyyyyyyyyyyyynnynnyyyyyyyyyyyny
    css-selector-type|Type selector|yyyaanyyyyyyyyyyyyyyyyynnynnyyyyynyynyyyy
    css-selector-universal|Universal selector *|yyyaanyyynnyyyyyyyyyyyynnynnyynyyyyyyyyyy
    css-shape-margin|shape-margin|yynnnn---nnynnnnnnnnny---yyyy-y----------
    css-shape-outside|shape-outside|yynnnn---nnynnnnnnnnny---yyyy-y----------
    css-sytem-ui|system-ui, ui-serif, ui-sans-serif, ui-rounded, ui-monospace|yyyyayyyannyyyayyayyaayyaayyayyyyy-------
    css-tab-size|tab-size|yynnn----nnyyynnnnn--y----yyy-n--nynnynyn
    css-table-layout|table-layout|yyyyy----nnnyyyyyyy--y----yyy-y----------
    css-text-align|text-align|yyyyaaaaaaayyyaaaaaaaayyyyyyyyyyyayyayyyy
    css-text-align-last|text-align-last|yyyyyy---n-nnnnnnnn--y----yyy-y----------
    css-text-decoration|text-decoration|yyyaayynyaayyyyyyyyyyyynyyynyyyyyaayaayyy
    css-text-decoration-color|text-decoration-color|yyyaannyynnyyyyyyyyyyyyyyyyyyyyyynyynyyyy
    css-text-decoration-line|text-decoration-line|yyyyyy---nnyyyyyyyyyny---yyyy-y--n--n----
    css-text-decoration-skip-ink|text-decoration-skip-ink|yynnnnnn-nnnnnnnnnnnnyy--yyyyyyyyn--n----
    css-text-decoration-style|text-decoration-style|yyyyyy---nnyyyyyyyyyny---yyyy-y--n--n----
    css-text-decoration-thickness|text-decoration-thickness|yynnnnnynnnnnnnnnnnnnyyynyyyyyyyynyynyyyy
    css-text-emphasis|text-emphasis|yyyynn---nnyyynnnnnnnn----yyy-y--nyynyyyy
    css-text-emphasis-position|text-emphasis-position|yynnnn---nnynnnnnnnnnn----yyy-y--nyynyyyy
    css-text-indent|text-indent|yyaaaayyyyyyyyyaaaaaayyyyyayyyayyyyyyyyyy
    css-text-justify|text-justify|nnanna---annannannnnnn----any-a--a--n----
    css-text-orientation|text-orientation|yyyyyy---nnyyyynnnnnny---yyyy-y--n--n----
    css-text-overflow|text-overflow|yyyaaynyynnyyyynnnnnnnyyyyyyyyyyynyynyyyy
    css-text-shadow|text-shadow|yynnnnyyynnnnnnyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-text-transform|text-transform|yyyyyyyyyaayyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-text-underline-offset|text-underline-offset|yynnnnnynnnnnnnnnnnnnyyynyyyyyyyynyynyyyy
    css-text-underline-position|text-underline-position|aayayy---nnnyaynnnnnny---yyyy-y--n--n----
    css-text-wrap|text-wrap|yynnnn---nnnnnnnnnnnny----yyy-y--n--n----
    css-transform|transform|yynnnnnnnnnnnnnnnnnnnyyyyyyyyynyynyynyyyy
    css-transition|transition|yynnnnnnnnnnnnnaaaaaaaynnyyn-ayyy--------
    css-unit-calc|CSS calc() function|yyyaaynnnnnnnnnnnnnnnyyyyyyyyyyyynyynyyyy
    css-unit-ch|ch unit|yyyyyynnnnnyyyynnnnnnyyyyyyyyyyyynyynyyyy
    css-unit-cm|cm unit|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-unit-em|em unit|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-unit-ex|ex unit|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-unit-in|in unit|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-unit-initial|initial unit|yyaaaynnnnnyyyynnnnnnyyyyyyyyyyyynyynyyyy
    css-unit-mm|mm unit|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-unit-pc|pc unit|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-unit-percent|% unit|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-unit-pt|pt unit|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-unit-px|px unit|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-unit-rem|rem unit|yyyyyynnnnnyyyynnnnnnyyyyyyyyyyyynyynyyyy
    css-unit-vh|vh unit|yayyyynnnnnyyyyyyyyyyyyynyyyyyynynyanyayy
    css-unit-vmax|vmax unit|yyyyyynnnnnyyyynnnnnnyyyyyyyyyyyynyanyayy
    css-unit-vmin|vmin unit|yyyyyynnnnnyyyynnnnnnyyynyyyyyyyynyanyayy
    css-unit-vw|vw unit|yyyyyynnnnnyyyyyyyyyyyyyyyyyyyynynyynyyyy
    css-user-select|user-select|yannn----nnnnnnnnnnnny----aaa-y--n--nn---
    css-variables|CSS Variables (Custom Properties)|yynnnnnnnnnnnnnnnnnnnyyyyyyyyynnynyynyyyy
    css-vertical-align|vertical-align|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    css-visibility|visibility|yynnnnnnnnnyyyyyyynyyyyyyyyyyyyyyyyyyyyyy
    css-white-space|white-space|yyyaayyyynnyyyyyaayyynyyayyyyyyyyyyayyaya
    css-white-space-collapse|white-space-collapse|yynnnn---nnnnnnnnnnnny----yyy-y----------
    css-widows|widows|yynnnn---nnyyyynnnnnny----yyy-y--n--n----
    css-width|width property|yyyyyyyyyayyyyyyyyyyyyyyyyyyyyyyayyyyyyyy
    css-word-break|word-break|aayaaaannynaaaannnnnnayyyyyaaayyynynnynyn
    css-word-spacing|word-spacing|yyyyyy---nnyyyyaaaaany---yyyy-y--a--a----
    css-word-wrap|word-wrap|yya-a----nn-yyny----------yaa------------
    css-writing-mode|writing-mode|yyyaaynnnnnyyyynnnnnnyyyyyyyyyynynyynyyyy
    css-z-index|z-index|yynnnnyyynnyyyyyyyyyyyyyyyyyyynyyyyyyyyyy
    html-abbr|<abbr> element|yyyyyynn-nnyyyynnnnnnyyy-yyy-nnyyy--y----
    html-acronym|<acronym> element|yyyyyy---nnyyyynnnnnnyyyyyyyy-n--y--y----
    html-address|address|yyyyyynnnyyyyyyyyyyyyyyyyyyyyyyyyyynyynnn
    html-align|align attribute|yyyyyyyyyyyayyyyyyyyyyyyyyayyayyyyyyyyyyy
    html-anchor-links|Local anchors|yyynyynnyyyyyyyannaynnnnnyynnnyynyynyynyy
    html-aria-describedby|aria-describedby attribute|yynnnnnnnnnyyyynnnnnnyyyynyyynnnynynnynyn
    html-aria-hidden|aria-hidden attribute|yyyyyynnnynyyyynnnnnnyyyynyyynyyynynnynyn
    html-aria-label|aria-label attribute|yyyyyynnnynyyyynnnnnnyyyynyyynyyynynnynyn
    html-aria-labelledby|aria-labelledby attribute|yynnnnnnnnnynyynnnnnnyyyynyyynynynynnynyn
    html-aria-live|aria-live attribute|yyyyyynnnannnnnnnnnnnyyyynyyynyyynynnynyn
    html-audio|<audio> element|yynnnnnnnnnnnnnnnnnnnyyyyynnnnnnnnnnnnnny
    html-background|background attribute|yyyaayyyyanyyyyyyyyyyyyyyyyyynyyyyyyyyyyy
    html-base|<base>|yyaaaannnynaaanaaaaaaynnnyannanannynnynyn
    html-bdi|<bdi> element|yynnnnnnnnnnnnnnnnnnnyyyyyyyynnyynynnynnn
    html-blockquote|<blockquote> element|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyayyyyyyyyyyy
    html-body|<body> element|yyaaaaaaayynaaaannannynnnynnnannnyyyyyyyy
    html-button-reset|<button type="reset"> element|yyyayyyyynnyynynnnnnnyayyayynnayynynnynan
    html-button-submit|<button type="submit"> element|yyyayyyyynnnnnyynyyyyyayyyyynnayynynnynan
    html-cellpadding|cellpadding attribute|yyyyyy---yyyyyyyyyyyyy---yyyy-y--y--y----
    html-cellspacing|cellspacing attribute|yyyyyy---yyyyyyyyyyyyy---yyyy-y--y--y----
    html-code|<code> element|yyyyyynnnyyyyyyyyyyyyyyyyyyyyyyyyy-------
    html-command-attribute|command and commandfor attributes|yynnnn---nnnn-nnnnnnna---yann----n-nn-nn-
    html-comments|HTML comments|yyyyyy---yyyyyyyyyyyyy---yyyy-y--y--y----
    html-del|<del> element|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    html-dfn|<dfn> element|yyyyyy---aayyyyyyyyyyyyyyyyyy-n--y--y----
    html-dialog|<dialog> element|yynnynnnnnnnnnnnnnnnnyyyyynnynnnynynnynnn
    html-dir|dir attribute|yyyyyaaaaaayyyyyyyyyyyyyyyyyyyyyynyynyyyy
    html-div|<div> element|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    html-doctype|HTML5 doctype|yyyyyyynynyyyyyyynyynnynynynnnyyyyyyyyyny
    html-form|<form> element|yyyayynnnnnaayyynyyyyynyyynnnnnnnnynnynnn
    html-h1-h6|<h1> to <h6> elements|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    html-height|height attribute|yyyyyyyyyayyyyyyyyyyyyyyyyyyynyyyyyyyyyyy
    html-hidden|hidden attribute|yynnnn---nnnnnnnnnn--yyyyyyyy-a--n--n----
    html-hr|<hr> element|yyyyyy---yyyyyyyyyyyyyyyyyyyy-y----------
    html-image-maps|Image maps|yyyyyyyyyynyyyyyynynnyyyyyyynnyyyyyyyyyyy
    html-img|<img> element|yyyyyyyy-yyyyyyyyyyyyyyy--yy-yyyy--------
    html-input-checkbox|<input type="checkbox"> element|yyyyyynnnnnyyyyyyyyyyynnnannnnyynnynnynnn
    html-input-hidden|<input type="hidden"> element|yyyyyynnnnnyyyyyyyyyyynnnannnnyynnynnynnn
    html-input-radio|<input type="radio"> element|yyyyyynnnnnyyyyyyyyyyynnnannnnyynnynnynnn
    html-input-reset|<input type="reset"> element|yyyayynnnnnyyyyyyyyyyynnnannnnyynnynnynnn
    html-input-submit|<input type="submit"> element|yyyayynnnnnnnyyynyyyyynnnynnnnyynnynnynnn
    html-input-text|<input type="text"> element|yyyyyynnnnnyyynyynyyynnnnannnnyynnynnynnn
    html-lang|lang attribute|yyyyyynyyyyyyyyaaaayyyyyyyyyynyyynynnynnn
    html-link|<link> element|yynnnnnnnyynnnnnnnnnnnnnnnnnnnnnnnynnynnn
    html-lists|<ul>, <ol> and <dl>|yyaaaayyyaaaaaaaaaaaayyyyyyyyyayyyyyyyyyy
    html-loading-attribute|loading attribute|yynnnnnnnnnnnnnnnnnnnyynnyynnaynynynnynnn
    html-mailto-links|mailto: links|yyyyyyanayyyyyyyyayyayyyyyyyayyyyyyyyyyay
    html-marquee|<marquee> element|yynnnnnyynnaayyayyayyyyyyyayynnnanynnynnn
    html-meta-color-scheme|color-scheme meta tag|ynnaan---nnnnnnnnnnnnnnnnynnnnnn-n--n----
    html-meter|<meter> element|yynnannnnnnyyyynnnnnnyyyyyyyynnyynynnynnn
    html-object|<object> element|aynnnnnnnnnnnnnnnnnnnannnannnnnnnnannannn
    html-p|<p> element|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    html-picture|<picture> element|aynnnnnnnnnnnnnnnnnnnyyyyynnnnnnynynnynnn
    html-popover|popover attribute|yynnnn---nnnnnnnnnnnnaynyayyynan-ny-ny-n-
    html-pre|<pre> element|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy-------
    html-progress|<progress> element|yynnannnnnnnnnnnnnnnnyyyyyyyynnyynynnynnn
    html-required|required attribute|yynnannnnnnnnyynnnnnnyanyyannnnyanynnynnn
    html-role|role attribute|yyyyyynnnynyyyyaaaaaayyyyyyyynyyynynnynnn
    html-rp|<rp> element|yynnannnnnnyyyyyyyyyyyyyyyyyynnyynynnynnn
    html-rt|<rt> element|yynnannnnnnyyyyyyyyyyyyyyyyyynnyynynnynnn
    html-ruby|<ruby> element|yynnannnnnnyyyyyyyyyyyyyyyyyynnyynynnynnn
    html-select|<select> element|yayayyyyynnyyyyynyyyyynnnayyynyynnynnynyn
    html-semantics|HTML5 semantics|yyaaaaaaannaaaannnnnnyyyyyyyyanyynynnynan
    html-small|<small> element|yyyyyynnnyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyny
    html-span|<span> element|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    html-srcset|srcset and sizes attributes|yynnnnnnnnnnnnnnnnnnnyyyyynnnnnnynynnynnn
    html-strike|<strike> element|yyyaayyyyyyyyyyyyyyyyyyyyyyyynyyyyyyyyyyy
    html-strong|<strong> element|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    html-style|<style> element|yyaaanyyyaayyyyyyyyyyynnnyyaayyynnyynyyyy
    html-svg|Embedded <svg> image|aynnnnyyynnnnnnnnnnnnyyyyyyyynnnynynnynnn
    html-table|<table> element|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    html-target|target attribute|aannnnnnnaaanaannnnnnaynnannnnnnynannannn
    html-textarea|<textarea> element|yyyyyyyyynnyyynyynyyynnnnayyanyynnynnynyn
    html-valign|valign attribute|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    html-video|<video> element|yannnnnnnnnynnnnnnnnnayyyynnnnnnnnynnynnn
    html-wbr|<wbr> element|yyynaynynnnyyyyyyyyyyyyyyyyyynnyynnnnnnyn
    html-width|width attribute|yyyyyyyyyayyyyyyyyyyyyyyyyyyynyyyyyyyyyyy
    image-apng|Animated PNG image format|yynynnyyynnyyynyyyyyyyyyyyyyyyyyyyyyyyyyy
    image-avif|AVIF image format|yyaaaaynynnyyyyyyyyyyyynyyyyyynnynnnnnnnn
    image-base64|Base 64 image format|yynnnnyyyanyyyyyyyyyyynyyyyyynyynayyayyyy
    image-bmp|BMP image format|yyayaayyyyyyyyyyyyyyyyyyyyyyyyyyyynyynyyy
    image-gif|GIF image format|yyyyyyyyyayyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    image-hdr|HDR image format|nnnnnnyynnnnnnnnnnnnnnyynnnnnnnnnnnnnnnnn
    image-heif|HEIF image format|yyaaaannnnnynynaynaynnnnnnaynnnnnnnnnnnnn
    image-ico|ICO image format|yyyyyyyyynyyyyyyyyyyyyyynyyyyyyyyyyyyyyyy
    image-jpg|JPG image format|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    image-mp4|Video as Image Assets|yynnnnyynnnnyynyynyynnyynnyynnnnynynnynnn
    image-png|PNG image format|yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    image-svg|SVG image format|yyaaaayyyyyyyyyyyyyyyyyyyyyyyynyyyyyyyyyy
    image-tiff|TIFF image format|yyayaanynnyynynnynnynnyynnyynynnynynnynnn
    image-webp|webP image format|yyaaaayyynyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
    """
}
