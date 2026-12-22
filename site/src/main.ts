import './styles/base.css';
import './styles/app.css';
import './styles/tour.css';
import './styles/try.css';
import { Demo } from './demo/demo';
import { Tour } from './tour/tour';

document.documentElement.classList.add('js');
new Tour();
new Demo();
