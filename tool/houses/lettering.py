"""Bake the shop lettering with Pillow. See README for font sources.

Four display groups match the interiors in buildings.dart. Each subsequent
block of sixteen is for a dedicated use, in the order in ShopNames.
"""
from pathlib import Path
import sys

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[2]
# Four independent merchants per row. Keep names short for narrow fasciae.
MERCHANTS = """
Salt Air|Red Fin|Low Tide|Wild Rose
Folio House|Quail Table|Apricot Cafe|Bay Laurel
Inkwell|The Rockfish|Finch Coffee|Lily & Fern
Gull Books|Butter Pier|Mira's Bakery|Heather Hill
Bay Bindery|One Oar|Juniper Tea|The Freesia
Plover Press|Crab & Rye|Dawn Espresso|Petal Post
Corner Type|Gold Skillet|Honey Crumb|Olive Grove
North Quill|Far Lantern|Pearl Coffee|Blue Iris
Open Leaves|Turnstone|Pip's Pies|Fawn Floral
Elm Paper|Kingfisher|Flour House|Poppy Lane
The Margins|Cast Net|Simone's|Marigold
Atlas Row|Clay Oven|The Scone|White Clover
Sunny Books|Red Kettle|Lark Cafe|Briar Moss
Foxglove Ink|Dory Grill|Citrus Press|Gardenia
Luna Records|Fire & Oak|Baker's Rest|Flora West
Small Hours|Dock Nine|Sugar Finch|Gold Dahlia
Fogbound|Salt & Reed|Half Slice|Blossom Bay
Good Measure|Nora's Diner|Kite Cafe|Stem & Stone
Finch & Page|Mackerel|Sunrise Tea|Cedar Flower
Ocean Print|Tide Kitchen|Coffee Hull|Violet Hill
Pebble Music|Bow & Stern|Buttercup|Sage Bouquet
Sea Glass|Pine Table|West Biscuit|Green Ribbon
Bridge Books|Pasta Vera|Fisher's Bun|Primrose
Acorn Press|Oar House|Cafe Luce|Jasmine Row
The Annex|Supper Bell|The Crust|Stem Shop
Pelican Arts|Lotus Wok|Nutmeg Cafe|Ivy & Ash
Lilac Books|Anchor Pot|May's Cakes|New Shoots
Old Compass|Raven Grill|Sunroom Tea|Yarrow
Compass Ink|Lemon Bowl|Bisou Bakery|Cove Garden
Quiet Paper|Alma's|Moon Cup|Little Birch
Silver Note|The Nettle|Coast Roast|Root & Rain
Seam & Sail|Copper Pan|Rosewater|Red Bud
Bay Station|Oak Spoon|Beach Buns|Meadow Shop
Page Eleven|Hill Street|Mint Cafe|Pale Orchid
The Archive|Bright Fish|Etta's Pies|Fern House
Needle Rock|The Kelp|Tin Mug|Bay Bloom
Sand & Yarn|Saffron|Flour Mill|Golden Stem
Blue Cover|West Wharf|Otter Coffee|Star Jasmine
Shell Books|Third Buoy|The Danish|Cypress Leaf
Map & Key|Rustic Spoon|Cafe Miel|Bloom Works
"""
SPECIALISTS = """
Pine Market|West Grocer|Moss Foods|Juno Market
Cove Market|Field Basket|Valley Foods|Harbor Deli
Grove Foods|Bay Basket|Ridge Market|Pear Foods
Green Market|Bayview Mart|Point Pantry|Hill Grocer
Cove Fuel|Delta Gas|Pier Fuel|Swift Gas
Hill Fuel|Ocean Gas|West Fuel|Arrow Gas
Point Gas|Orca Fuel|Jetty Gas|Canyon Fuel
Sun Gas|Ridge Fuel|Slope Gas|Vista Fuel
Motel Sol|Cove Inn|Moon Motel|Pine Motel
Hillside Inn|Grove Motel|Sand Inn|Capri Motel
Dune Motel|Paloma Inn|Palm Motel|Bay Motel
Surf Inn|Shore Motel|Pueblo Inn|Hill Motel
Pine Lodge|Otter Lodge|Moss Lodge|Ridge Lodge
Oak Lodge|Alder Inn|Owl Lodge|Cypress Inn
Brook Lodge|Hawk Lodge|Canyon Inn|Raven Lodge
Lupine Inn|Hollow Lodge|Redwood Inn|Rill Lodge
West Packing|Cove Feed|Bay Produce|Delta Supply
Orchard Co.|Quail Grain|Mill Depot|Oak Supply
Silo Feed|Hill Packing|Pine Supply|Barn Depot
Cliff Grain|Field Supply|Bay Packing|Seed Mill
Oak School|Vista School|Bay School|Hill School
West School|Dune School|Park School|Reed School
Pond School|Vale School|Pine School|Lake School
Cove School|Elm School|Arts School|Glen School
"""
NAMES = [name for line in (MERCHANTS + SPECIALISTS).splitlines() for name in line.split('|') if name]
WIDTH, HEIGHT = 432, 80


def bake(folder):
    assert len(NAMES) == len(set(n.casefold() for n in NAMES)) == 256
    # Three unrelated masks share each RGB cell. Use a generous inset for
    # mip filtering, no font files or rasterizer needed in the player.
    masks = [Image.new('L', (6*WIDTH, 15*HEIGHT)) for _ in range(3)]
    faces = []
    for path, weight in [(folder/'librecaslontext.ttf', 685),
                         (folder/'lobster.ttf', None),
                         (folder/'oswald.ttf', 610),
                         (ROOT/'assets/fonts/Overpass.ttf', 790)]:
        face = ImageFont.truetype(str(path), 280)
        if weight:
            face.set_variation_by_axes([weight])
        faces.append(face)
    for i, name in enumerate(NAMES):
        style = (i*7 + (i//4)*3) % 4 if i < 160 else (0, 2, 1, 3)[i%4]
        font = faces[style]
        if style >= 2 or (style == 0 and i%3 == 0):
            name = name.upper()
        l, t, r, b = font.getbbox(name)
        ink = Image.new('L', (r-l, b-t))
        ImageDraw.Draw(ink).text((-l, -t), name, font=font, fill=255)
        ink.thumbnail(((WIDTH-36)*4, (HEIGHT-18)*4), Image.Resampling.LANCZOS)
        w, h = round(ink.width/4), round(ink.height/4)
        ink = ink.resize((w, h), Image.Resampling.LANCZOS)
        tile, plane = divmod(i, 3)
        masks[plane].paste(ink, (tile%6*WIDTH+(WIDTH-w)//2, tile//6*HEIGHT+(HEIGHT-h)//2))
    Image.merge('RGB', masks).save(ROOT/'assets/world/shop_signs.png')


if __name__ == '__main__':
    bake(Path(sys.argv[1]))
