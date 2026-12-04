// What the agent actor may do on the Kubernetes API, in one namespace:
//   configmaps         GET (item, list), POST, PUT (item)
//   workflows          GET (item, list), POST
//   workflowtemplates  GET (item, list)
// Everything else, including watch and follow requests, is refused.
const NAME = "[a-z0-9]([-a-z0-9.]*[a-z0-9])?";
const escape = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

export function rules(ns: string): [RegExp, ReadonlySet<string>][] {
  const n = escape(ns);
  const table: [string, string[]][] = [
    [`/api/v1/namespaces/${n}/configmaps`, ["GET", "POST"]],
    [`/api/v1/namespaces/${n}/configmaps/${NAME}`, ["GET", "PUT"]],
    [`/apis/argoproj\\.io/v1alpha1/namespaces/${n}/workflows`, ["GET", "POST"]],
    [`/apis/argoproj\\.io/v1alpha1/namespaces/${n}/workflows/${NAME}`, ["GET"]],
    [`/apis/argoproj\\.io/v1alpha1/namespaces/${n}/workflowtemplates`, ["GET"]],
    [`/apis/argoproj\\.io/v1alpha1/namespaces/${n}/workflowtemplates/${NAME}`, ["GET"]],
  ];
  return table.map(([pattern, methods]) => [new RegExp(`^${pattern}$`), new Set(methods)]);
}

/**
 * `pathname` and `search` must be the ones that are forwarded: checking one form of the path and
 * forwarding another (encoded, with dot segments) would open a bypass.
 */
export function allowed(method: string, pathname: string, search: URLSearchParams, ns: string): boolean {
  if (search.has("watch") || search.has("follow")) return false;
  return rules(ns).some(([rx, methods]) => rx.test(pathname) && methods.has(method));
}
