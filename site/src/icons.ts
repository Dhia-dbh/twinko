/// Material icons, the set the app uses.
import back from '@material-design-icons/svg/round/arrow_back.svg?raw';
import check from '@material-design-icons/svg/round/check.svg?raw';
import doneAll from '@material-design-icons/svg/round/done_all.svg?raw';
import expand from '@material-design-icons/svg/round/open_in_full.svg?raw';
import folder from '@material-design-icons/svg/outlined/folder.svg?raw';
import grid from '@material-design-icons/svg/round/grid_view.svg?raw';
import library from '@material-design-icons/svg/outlined/photo_library.svg?raw';
import next from '@material-design-icons/svg/round/chevron_right.svg?raw';
import prev from '@material-design-icons/svg/round/chevron_left.svg?raw';
import settings from '@material-design-icons/svg/outlined/settings.svg?raw';
import star from '@material-design-icons/svg/round/star.svg?raw';
import touch from '@material-design-icons/svg/outlined/touch_app.svg?raw';
import trash from '@material-design-icons/svg/outlined/delete.svg?raw';
import undo from '@material-design-icons/svg/round/undo.svg?raw';

const ICONS = { back, check, doneAll, expand, folder, grid, library, next, prev, settings, star, touch, trash, undo };
export type IconName = keyof typeof ICONS;

export function icon(name: IconName, size = 24): SVGElement {
  const t = document.createElement('template');
  t.innerHTML = ICONS[name].trim();
  const svg = t.content.firstElementChild as SVGElement;
  svg.setAttribute('width', String(size));
  svg.setAttribute('height', String(size));
  svg.setAttribute('fill', 'currentColor');
  svg.setAttribute('aria-hidden', 'true');
  return svg;
}
