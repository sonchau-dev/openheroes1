# Patch notes

## 26 December 2026

- The sunrise card with the date shows again when a new day starts.
- The edge of the explored area has the original's outline, with straight
  diagonal sides around a hero.

## 25 December 2026

This update fixes places where the game played differently from the DOS
original. Each fix follows what the original's own program does.

**After updating, run `tools/setup.gd` again**, as in the guide for your
platform. The scenarios need converting again for the new starting positions
and right-click names. Saves from the previous version still load.

### Scenarios and campaign

- Towns, buildings, garrisons and heroes placed by a scenario's author are now
  used. Several scenarios start differently because of this.
- On maps where nobody owns a town, each player draws one of the four starting
  castles at random. Outside the campaign, castles nobody draws become plain
  towns.
- Random monsters are drawn from the original's strength ranges, so weak spots
  can hold Pikemen or Dwarves and general ones no longer roll Dragons.
- Every campaign kingdom starts with the original's treasury. The enemy lord
  stays in the castle a mission is about, and 20 Dragons guard the last city.
- Restarting or replaying a campaign mission rolls it again.

### Towns and recruiting

- Neutral towns grow every week and keep what they have grown.
- Dwellings on the map stop at 100 creatures. Archer and Dwarf cabins grow by
  2 to 4 a week.
- A Mage Guild refills only the spells it holds.
- Taking a town teaches the hero its guild's spells, and so does arriving by
  Town Gate.
- Taverns are filled the original's way. A dismissed hero keeps their
  artifacts.
- The Thieves' Guild counts towns and castles separately and rates each army
  together with its hero.
- The split window starts at 0, and equal stacks merge when two heroes swap.
- Dismissing an army asks first.

### Adventure map

- Of two equally short routes, the hero takes the one the original takes.
- A monster guarding an object is fought before the object is visited.
- Ships can cut a corner of land and land beside a monster.
- A Shipwreck is searched from the shore.
- With a town selected, clicking the ground or pressing an arrow key no longer
  moves the last hero.
- Movement left over that is too small for another step is lost.
- Right-clicking names scenery and buildings correctly, and the side buttons
  explain themselves.
- Signposts name the nearest town by walking distance.
- The X lies under the puzzle pieces from the start, and the puzzle picture is
  no longer half a tile off.

### Spells on the map

- Dimension Door works around the hero, wherever the map was scrolled. At sea
  it lands on water.
- A failed Town Gate costs movement.
- Summon Boat brings the hero's own last boat, and costs its charge when it
  fails.
- Identify Hero can be cast again on the same day.

### Map sites and loot

- A second site of the same kind, such as another fountain, adds nothing until
  the hero's next battle.
- Dragon City has five fresh Dragons for every attack, whoever owns it.
- Losing an artifact that gives Knowledge lowers the hero's spell charges.
- If one spell destroys both armies, both heroes fall and nobody wins.

### Battle

- The attacker goes first when speeds are equal.
- A stack hit while blinded strikes back at full damage, and a stack cured in
  time still gets its turn.
- Damage is rounded once, at the end.
- The arrow tower, the catapult and the wall's defense bonus follow the
  original's rules.
- You cannot aim a spell at Dragons or a stack under Anti-Magic. Fireball can
  be aimed at bare ground.
- The defender of any town, walled or not, cannot retreat.
- The battlefield matches the place that was attacked, with its own ground and
  horizon. Graveyards have their own.
- Any key ends auto combat.

### Computer players

- Income depends on the computer's level. Dumb earns less gold, Smart and
  Genius earn more and get some free resources.
- Computer kingdoms can grow past three heroes.
- A computer hero carrying valuable artifacts may flee a losing battle.
  A hero of yours on auto combat may too.
- Computer heroes keep going after beating another computer's hero or taking a
  town, and can plan a route past an enemy hero.
- A full computer army trades a weak stack for better recruits.
- Computer heroes choose between a chest's gold and its experience, and leave
  strong guards alone at bad odds.
- When it is saving wood for a shipyard or boat and runs short, the computer
  stops buying buildings and creatures.
- After a computer hero fights you, the computer's turn continues where it
  stopped instead of starting over.
- In battle, the computer's flyers land on the near side of their target, and
  it judges Haste and Slow by a stack's current speed.
