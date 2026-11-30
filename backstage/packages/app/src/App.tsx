import { createApp } from '@backstage/frontend-defaults';
import catalogPlugin from '@backstage/plugin-catalog/alpha';
import { navModule } from './modules/nav';
import { homeModule } from './modules/home';
import { likeC4Module } from './modules/likec4';

export default createApp({
  features: [catalogPlugin, navModule, homeModule, likeC4Module],
});
