"""OSM points of interest. Keep the pin as well as the closest driving station."""

# Centres of the two pier footprints in OSM building relation 19109535.
TOWERS = [(-122.47923435, 37.82550260), (-122.47789205, 37.81401440)]

# For a distant island the closest point on the road is a view, not a turnoff.
# Coordinates are longitude, latitude, in the same order as common.world.
PINS = {
    "Vista Point": (-122.479636, 37.8322873, "From the Marin overlook the bridge runs south toward San Francisco."),
    "Golden Gate Bridge": (-122.4785632, 37.8197585, "Two orange towers carry US 101 and Highway 1 across the strait."),
    "Marin Headlands": (-122.483247, 37.829673, "Battery Spencer looks down on the north tower."),
    "Angel Island": (-122.4326, 37.8614, "Mount Livermore rises above the island in the bay."),
    "Alcatraz": (-122.423, 37.8267, "The former prison stands on a small island east of the bridge."),
    "Fort Point": (-122.47706, 37.81045, "A steel arch carries the road over the brick fort."),
    "Golden Gate Toll Plaza": (-122.47566, 37.80717, "The southbound lanes fan out beneath the toll canopy."),
    "Crissy Field": (-122.4647, 37.8041, "The former airfield stretches along the bay east of the toll plaza."),
    "Presidio": (-122.47236, 37.80431, "Exit 438 takes Highway 1 south through the Presidio."),
    "MacArthur Tunnel": (-122.46959, 37.79615, "Four lanes pass beneath the Presidio golf course."),
    "Lake Street": (-122.4727203, 37.7863168, "Park Presidio Boulevard enters the Richmond District here."),
    "Golden Gate Park": (-122.47355, 37.7694, "The drive winds past the lake at the foot of Strawberry Hill."),
    "19th Avenue": (-122.47707, 37.7624, "Streetcars cross the avenue at Judah Street in the Sunset."),
    "Stern Grove": (-122.4777, 37.73566, "A wooded hollow runs west from the avenue toward Pine Lake."),
    "Daly City": (-122.4702, 37.689, "The highway shares the freeway past the hills of Daly City."),
    "Sharp Park": (-122.48966, 37.63137, "A fishing pier reaches into the Pacific at the end of the promenade."),
    "Devil’s Slide": (-122.5191, 37.5742, "The old cliff road winds above the surf beside the Tom Lantos tunnels."),
    "Gray Whale Cove": (-122.51311, 37.56069, "A steep path leads down to the beach between two headlands."),
    "Pillar Point": (-122.4993, 37.495, "The big waves at Mavericks break beyond the harbor entrance."),
    "Pescadero": (-122.3827, 37.2552, "Pescadero Creek Road leads inland from the marsh to the village."),
    "Bean Hollow": (-122.41453, 37.23319, "Sandstone shelves surround the tide pools at Bean Hollow State Beach."),
    "Año Nuevo": (-122.3375, 37.1086, "Elephant seals come ashore on the dunes across from Año Nuevo Island."),
    "Wilder Ranch": (-122.07082, 36.96199, "The old dairy ranch stands between the highway and the bluffs."),
    "Point Lobos": (-121.9424, 36.5168, "Monterey cypresses cling to the granite above the coves."),
    "Point Sur": (-121.9019, 36.3065, "A lighthouse stands on a volcanic rock joined to the shore by sand."),
    "Little Sur River": (-121.88539, 36.33253, "The river winds through the valley to a sandbar at the coast."),
    "Andrew Molera State Park": (-121.844, 36.288, "A trail follows the Big Sur River through the meadows to the beach."),
    "McWay Falls": (-121.6729, 36.1575, "A stream drops over the cliff into a sheltered cove."),
    "Salmon Creek": (-121.3591, 35.815, "A short trail follows the creek inland to a waterfall."),
    "Piedras Blancas": (-121.2895, 35.6652, "The white lighthouse marks the rocky point north of San Simeon."),
    "Elephant Seal Vista Point": (-121.2578, 35.6639, "A boardwalk overlooks the seals resting on the beach."),
    "Hearst Castle": (-121.1666, 35.6852, "The towers of Casa Grande rise above the ranch on the ridge."),
}
