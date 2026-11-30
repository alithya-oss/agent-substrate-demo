/*
 * Copyright 2026 The Alithya OSS Authors
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */
import {
  AuditorService,
  HttpAuthService,
  PermissionsService,
} from '@backstage/backend-plugin-api';
import { CatalogService } from '@backstage/plugin-catalog-node';
import {
  InputError,
  NotAllowedError,
  NotFoundError,
  ServiceUnavailableError,
} from '@backstage/errors';
import { AuthorizeResult } from '@backstage/plugin-permission-common';
import express from 'express';
import Router from 'express-promise-router';
import { z } from 'zod/v3';
import { agentRemediationApprovePermission } from './permissions';
import { RemediationService } from './service';

export const WORKFLOW_SELECTOR_ANNOTATION =
  'argoworkflows.argoproj.io/workflow-selector';

const entityRefSchema = z.string().min(1).max(512);
const decisionSchema = z.object({
  entityRef: entityRefSchema,
  decision: z.enum(['approve', 'cancel']),
});

export async function createRouter(options: {
  httpAuth: HttpAuthService;
  catalog: CatalogService;
  permissions: PermissionsService;
  auditor: AuditorService;
  service: RemediationService;
}): Promise<express.Router> {
  const { httpAuth, catalog, permissions, auditor, service } = options;
  const router = Router();
  router.use(express.json());

  /** Reads the workflow selector of the entity, as the requesting user. */
  async function selectorOf(req: express.Request, entityRef: string) {
    const credentials = await httpAuth.credentials(req, { allow: ['user'] });
    const entity = await catalog.getEntityByRef(entityRef, { credentials });
    if (!entity) {
      throw new NotFoundError(`Entity ${entityRef} not found`);
    }
    const selector =
      entity.metadata.annotations?.[WORKFLOW_SELECTOR_ANNOTATION]?.trim();
    if (!selector) {
      throw new InputError(
        `Entity ${entityRef} has no ${WORKFLOW_SELECTOR_ANNOTATION} annotation`,
      );
    }
    return { selector, credentials };
  }

  router.get('/incidents', async (req, res) => {
    const parsed = entityRefSchema.safeParse(req.query.entityRef);
    if (!parsed.success) {
      throw new InputError('Query parameter entityRef is required');
    }
    const { selector } = await selectorOf(req, parsed.data);
    res.json({ items: await service.listIncidents(selector) });
  });

  router.post('/incidents/:id/approval', async (req, res) => {
    const parsed = decisionSchema.safeParse(req.body);
    if (!parsed.success) {
      throw new InputError(parsed.error.toString());
    }
    const { entityRef, decision } = parsed.data;
    const { selector, credentials } = await selectorOf(req, entityRef);

    const [result] = await permissions.authorize(
      [{ permission: agentRemediationApprovePermission }],
      { credentials },
    );
    if (result.result !== AuthorizeResult.ALLOW) {
      throw new NotAllowedError('Not allowed to approve remediations');
    }

    const auditorEvent = await auditor.createEvent({
      eventId: 'remediation-decision',
      severityLevel: 'medium',
      request: req,
      meta: { entityRef, incident: req.params.id, decision },
    });
    try {
      const actor = credentials.principal.userEntityRef;
      const outcome = await service.decide(
        selector,
        req.params.id,
        decision,
        actor,
      );
      await auditorEvent.success({ meta: outcome });
      res.json({ ...outcome, decision });
    } catch (error) {
      await auditorEvent.fail({ error: error as Error });
      throw error;
    }
  });

  return router;
}

/** Router used when `agentRemediation` is missing from the configuration. */
export function notConfiguredRouter(): express.Router {
  const router = Router();
  router.use('/incidents', () => {
    throw new ServiceUnavailableError(
      'The agent-remediation backend is not configured (agentRemediation)',
    );
  });
  return router;
}
