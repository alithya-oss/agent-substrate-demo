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
import { useCallback, useEffect, useState } from 'react';
import { useApi } from '@backstage/frontend-plugin-api';
import { stringifyEntityRef } from '@backstage/catalog-model';
import { useEntity } from '@backstage/plugin-catalog-react';
import {
  Alert,
  Button,
  Card,
  CardBody,
  CardHeader,
  Flex,
  Skeleton,
  Tag,
  TagGroup,
  Text,
} from '@backstage/ui';
import { agentRemediationApiRef, Decision, Incident } from '../../api';
import { WorkflowDag } from './WorkflowDag';
import styles from './RemediationCard.module.css';

const POLL_MS = 3000;
const ACTIVE = new Set(['Pending', 'Running']);

function time(at: string) {
  const date = new Date(at);
  return Number.isNaN(date.getTime()) ? '' : date.toLocaleTimeString();
}

/**
 * Entity card: what the agent reasoned, the Argo Workflow it submitted, and
 * Approve / Cancel when the workflow waits on its human-approval step.
 */
export const RemediationCard = () => {
  const { entity } = useEntity();
  const api = useApi(agentRemediationApiRef);
  const entityRef = stringifyEntityRef(entity);

  const [incidents, setIncidents] = useState<Incident[]>();
  const [error, setError] = useState<Error>();
  const [pending, setPending] = useState<Decision>();
  const [decisionError, setDecisionError] = useState<Error>();

  const load = useCallback(async () => {
    try {
      setIncidents(await api.listIncidents(entityRef));
      setError(undefined);
    } catch (e) {
      setError(e as Error);
    }
  }, [api, entityRef]);

  const incident = incidents?.[0];
  const active =
    !incident?.workflow || ACTIVE.has(incident.workflow.phase ?? '');

  useEffect(() => {
    load();
  }, [load]);

  // Poll while the remediation runs or waits for a human.
  useEffect(() => {
    if (incidents && !active) return undefined;
    const timer = setInterval(load, POLL_MS);
    return () => clearInterval(timer);
  }, [load, incidents, active]);

  const decide = async (decision: Decision) => {
    if (!incident) return;
    setPending(decision);
    setDecisionError(undefined);
    try {
      await api.decide(entityRef, incident.id, decision);
      await load();
    } catch (e) {
      setDecisionError(e as Error);
    } finally {
      setPending(undefined);
    }
  };

  return (
    <Card>
      <CardHeader>
        <Flex justify="between" align="center">
          <Text as="h3" variant="title-small">
            Self-healing
          </Text>
          {incident && (
            <TagGroup aria-label="Incident">
              <Tag size="small">{incident.id}</Tag>
              {incident.workflow && (
                <Tag size="small">{incident.workflow.phase}</Tag>
              )}
            </TagGroup>
          )}
        </Flex>
      </CardHeader>
      <CardBody>
        {error && (
          <Alert
            status="danger"
            icon
            title="Could not load the remediation"
            description={error.message}
          />
        )}
        {!incidents && !error && <Skeleton width="100%" height={120} />}
        {incidents && !incident && (
          <Text color="secondary">No incident handled by the agent.</Text>
        )}
        {incident && (
          <Flex direction="column" gap="4">
            <section className={styles.section}>
              <Text as="h4" variant="body-medium" weight="bold">
                Agent reasoning
              </Text>
              {incident.reasoning.length === 0 ? (
                <Text color="secondary">No reasoning yet.</Text>
              ) : (
                <ol className={styles.reasoning}>
                  {incident.reasoning.map((step, i) => (
                    <li key={i} className={styles.step}>
                      <Text variant="body-small" weight="bold">
                        {step.step}
                        <br />
                        <Text variant="body-x-small" color="secondary">
                          {time(step.at)}
                        </Text>
                      </Text>
                      <Text variant="body-small">{step.text}</Text>
                    </li>
                  ))}
                </ol>
              )}
            </section>

            <section className={styles.section}>
              <Text as="h4" variant="body-medium" weight="bold">
                Argo Workflow
                {incident.workflow && (
                  <Text variant="body-small" color="secondary">
                    {' '}
                    {incident.workflow.name}
                  </Text>
                )}
              </Text>
              {incident.workflow ? (
                <div className={styles.dagFrame}>
                  <WorkflowDag nodes={incident.workflow.nodes} />
                </div>
              ) : (
                <Text color="secondary">No workflow submitted.</Text>
              )}
            </section>

            {incident.approval.state === 'pending' && (
              <section className={styles.approval}>
                <Flex direction="column" gap="3">
                  <Text weight="bold">
                    This remediation is critical and waits for a human.
                  </Text>
                  <Flex gap="2">
                    <Button
                      variant="primary"
                      isPending={pending === 'approve'}
                      isDisabled={pending !== undefined}
                      onPress={() => decide('approve')}
                    >
                      Approve
                    </Button>
                    <Button
                      variant="secondary"
                      destructive
                      isPending={pending === 'cancel'}
                      isDisabled={pending !== undefined}
                      onPress={() => decide('cancel')}
                    >
                      Cancel
                    </Button>
                  </Flex>
                </Flex>
              </section>
            )}
            {incident.approval.state === 'approved' && (
              <Text color="success">Approved.</Text>
            )}
            {incident.approval.state === 'cancelled' && (
              <Text color="danger">Cancelled.</Text>
            )}
            {decisionError && (
              <Alert
                status="danger"
                icon
                title="Decision refused"
                description={decisionError.message}
              />
            )}
          </Flex>
        )}
      </CardBody>
    </Card>
  );
};
