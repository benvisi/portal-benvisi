import { useQuery } from "@tanstack/react-query";

import { EMPLOYEES_QUERY_KEY, OBSERVADORES_QUERY_KEY } from "@/config/constants";
import { supabase } from "@/integrations/supabase/client";
import { isEmployee, type Employee } from "@/integrations/supabase/contracts";

type EmployeeListRpc = "list_active_employees" | "list_observadores";

async function fetchEmployees(rpc: EmployeeListRpc): Promise<Employee[]> {
  const { data, error } = await supabase.rpc(rpc);

  if (error) throw error;

  const rows = Array.isArray(data) ? data : [];
  const employees = rows.filter(isEmployee);

  employees.sort((a, b) => a.nome.localeCompare(b.nome, "pt-BR"));
  return employees;
}

/**
 * Normal employee selector ("/"). Excludes Observador rows server-side
 * (list_active_employees), so they never need filtering here.
 */
export function useEmployeeQuery() {
  return useQuery({
    queryKey: EMPLOYEES_QUERY_KEY,
    queryFn: () => fetchEmployees("list_active_employees"),
    staleTime: 60_000,
  });
}

/**
 * Observador selector ("/observador") — mirrors useEmployeeQuery exactly,
 * backed by list_observadores instead, which is scoped to cargo =
 * 'Observador' and therefore always disjoint from the normal list.
 */
export function useObservadorQuery() {
  return useQuery({
    queryKey: OBSERVADORES_QUERY_KEY,
    queryFn: () => fetchEmployees("list_observadores"),
    staleTime: 60_000,
  });
}
