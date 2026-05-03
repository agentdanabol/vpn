# =============================================================================
# MikroTik: Antifilter List Auto-Updater
# =============================================================================
# Downloads RKN blocklist from antifilter.download and imports as address list.
# Run this script via scheduler every 6-12 hours.
# =============================================================================
# Prerequisites: Working internet and DNS on the router
# =============================================================================

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------
:local listName "route-via-vpn"
:local antifilterUrl "https://antifilter.download/list/allyouneed.lst"
:local tempFile "antifilter.lst"
:local logPrefix "ANTIFILTER"

# ---------------------------------------------------------------------------
# Download the list
# ---------------------------------------------------------------------------
:log info "$logPrefix: Starting antifilter list update..."

:do {
    /tool fetch url=$antifilterUrl dst-path=$tempFile mode=https
    :log info "$logPrefix: Download complete"
} on-error={
    :log error "$logPrefix: Failed to download antifilter list"
    :error "Download failed"
}

# ---------------------------------------------------------------------------
# Remove old antifilter entries (keep manually added domains)
# ---------------------------------------------------------------------------
:log info "$logPrefix: Removing old antifilter entries..."
:local count 0
:foreach i in=[/ip firewall address-list find where list=$listName and comment~"antifilter"] do={
    /ip firewall address-list remove $i
    :set count ($count + 1)
}
:log info "$logPrefix: Removed $count old entries"

# ---------------------------------------------------------------------------
# Import new entries
# ---------------------------------------------------------------------------
:log info "$logPrefix: Importing new entries..."
:local newCount 0

:do {
    :local fileContent [/file get $tempFile contents]
    :local lineStart 0
    :local lineEnd 0
    :local fileLen [:len $fileContent]

    :while ($lineEnd < $fileLen) do={
        :set lineEnd [:find $fileContent "\n" $lineStart]
        :if ([:typeof $lineEnd] = "nil") do={
            :set lineEnd $fileLen
        }

        :local line [:pick $fileContent $lineStart $lineEnd]
        :set lineStart ($lineEnd + 1)

        # Skip empty lines and comments
        :if ([:len $line] > 0 && [:pick $line 0 1] != "#") do={
            :local addr [:pick $line 0 [:len $line]]
            # Remove trailing \r if present
            :if ([:pick $addr ([:len $addr] - 1) [:len $addr]] = "\r") do={
                :set addr [:pick $addr 0 ([:len $addr] - 1)]
            }

            :do {
                /ip firewall address-list add list=$listName address=$addr \
                    comment="antifilter" timeout=1d
                :set newCount ($newCount + 1)
            } on-error={}
        }
    }
} on-error={
    :log error "$logPrefix: Error parsing antifilter list"
}

# ---------------------------------------------------------------------------
# Cleanup
# ---------------------------------------------------------------------------
/file remove $tempFile
:log info "$logPrefix: Update complete. Added $newCount entries."

# =============================================================================
# SCHEDULER SETUP (run once manually in terminal):
# =============================================================================
# /system scheduler add name=update-antifilter \
#     interval=6h \
#     on-event="/system script run update-antifilter" \
#     start-time=startup \
#     comment="Update antifilter blocklist"
#
# /system script add name=update-antifilter \
#     source=[/file get 03-update-antifilter.rsc contents]
# =============================================================================
