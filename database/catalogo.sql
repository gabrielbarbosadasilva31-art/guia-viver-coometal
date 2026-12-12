-- Guia Viver Coometal: CATÁLOGO DIGITAL dos comércios (R$ 30, valor único)
-- Rodar no Supabase > SQL Editor DEPOIS dos outros arquivos .sql.
-- Pode rodar de novo sem problema (não apaga nada).
--
-- Como funciona:
--  * Só comércio com catálogo LIGADO (pela Área do organizador) tem catálogo.
--  * Cada catálogo tem um CÓDIGO SECRETO. O link do painel do comerciante
--    leva esse código; quem tem o link consegue editar SÓ aquele catálogo.
--  * O site nunca grava direto nas tabelas: sempre por estas funções.

-- 1) Configuração de cada catálogo (1 por comércio)
create table if not exists public.catalogos (
  vizinho_id bigint primary key references public.vizinhos(id) on delete cascade,
  created_at timestamptz not null default now(),
  token uuid not null default gen_random_uuid(),
  ativo boolean not null default true,
  modelo text not null default 'mercado' check (modelo in ('lanche','mercado','servico')),
  usa_opcoes boolean not null default false,   -- tamanhos, adicionais...
  usa_estoque boolean not null default false,  -- controlar quantidade
  mostra_preco boolean not null default true,
  entrega boolean not null default true,
  retirada boolean not null default true,
  taxa numeric(8,2) not null default 0 check (taxa >= 0 and taxa < 1000),
  aviso text check (char_length(aviso) <= 200)
);
alter table public.catalogos enable row level security;

-- 2) Produtos / serviços de cada catálogo
create table if not exists public.cat_itens (
  id bigint generated always as identity primary key,
  vizinho_id bigint not null references public.catalogos(vizinho_id) on delete cascade,
  categoria text not null default 'Produtos' check (char_length(categoria) between 1 and 40),
  nome text not null check (char_length(nome) between 1 and 80),
  descricao text check (char_length(descricao) <= 300),
  preco numeric(10,2) check (preco is null or (preco >= 0 and preco < 100000)),  -- vazio = "a combinar"
  foto text check (foto is null or foto ~ '^https://baywxuhjfgblsfyoctwc\.supabase\.co/storage/v1/object/public/fotos/[A-Za-z0-9._-]+\.jpg$'),
  disponivel boolean not null default true,
  oculto boolean not null default false,
  qtd int check (qtd is null or (qtd >= 0 and qtd < 100000)),
  opcoes jsonb not null default '[]'::jsonb check (jsonb_typeof(opcoes) = 'array' and pg_column_size(opcoes) < 8000),
  ordem int not null default 0
);
create index if not exists cat_itens_viz on public.cat_itens(vizinho_id);
alter table public.cat_itens enable row level security;

-- 3) O que o público enxerga (sem o código secreto, sem itens ocultos)
create or replace view public.catalogo_pub as
  select vizinho_id, modelo, usa_opcoes, usa_estoque, mostra_preco, entrega, retirada, taxa, aviso
  from public.catalogos where ativo;

create or replace view public.cat_itens_pub as
  select i.id, i.vizinho_id, i.categoria, i.nome, i.descricao,
         case when c.mostra_preco then i.preco end as preco,
         i.foto,
         (i.disponivel and (not c.usa_estoque or i.qtd is null or i.qtd > 0)) as disponivel,
         coalesce(c.usa_estoque and i.qtd between 1 and 3, false) as ultimas,
         case when c.usa_opcoes then i.opcoes else '[]'::jsonb end as opcoes,
         i.ordem
  from public.cat_itens i join public.catalogos c on c.vizinho_id = i.vizinho_id
  where c.ativo and not i.oculto;

grant select on public.catalogo_pub, public.cat_itens_pub to anon, authenticated;

-- 4) Conferir o código secreto (uso interno)
create or replace function public.cat_ok(vid bigint, tk uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from catalogos where vizinho_id = vid and token = tk and ativo);
$$;
revoke all on function public.cat_ok(bigint, uuid) from anon, authenticated, public;

-- 5) Funções do PAINEL DO COMERCIANTE
create or replace function public.cat_painel(vid bigint, tk uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not cat_ok(vid, tk) then return null; end if;
  return jsonb_build_object(
    'nome', (select nome from vizinhos where id = vid),
    'cfg', (select to_jsonb(c) - 'token' from catalogos c where vizinho_id = vid),
    'itens', coalesce((select jsonb_agg(to_jsonb(i) order by i.ordem, i.id) from cat_itens i where vizinho_id = vid), '[]'::jsonb));
end $$;

create or replace function public.cat_cfg(vid bigint, tk uuid, d jsonb) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not cat_ok(vid, tk) then return false; end if;
  update catalogos set
    modelo = coalesce(d->>'modelo', modelo),
    usa_opcoes = coalesce((d->>'usa_opcoes')::boolean, usa_opcoes),
    usa_estoque = coalesce((d->>'usa_estoque')::boolean, usa_estoque),
    mostra_preco = coalesce((d->>'mostra_preco')::boolean, mostra_preco),
    entrega = coalesce((d->>'entrega')::boolean, entrega),
    retirada = coalesce((d->>'retirada')::boolean, retirada),
    taxa = coalesce((d->>'taxa')::numeric, taxa),
    aviso = nullif(trim(coalesce(d->>'aviso', aviso, '')), '')
  where vizinho_id = vid;
  return true;
end $$;

create or replace function public.cat_item(vid bigint, tk uuid, d jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare iid bigint := (d->>'id')::bigint; op jsonb := coalesce(d->'opcoes', '[]'::jsonb); g jsonb;
begin
  if not cat_ok(vid, tk) then return null; end if;
  -- opções: no máximo 6 grupos com até 20 escolhas cada
  if jsonb_typeof(op) <> 'array' or jsonb_array_length(op) > 6 then raise exception 'opcoes invalidas'; end if;
  for g in select * from jsonb_array_elements(op) loop
    if jsonb_typeof(g->'o') <> 'array' or jsonb_array_length(g->'o') > 20 then raise exception 'opcoes invalidas'; end if;
  end loop;
  if iid is null then
    if (select count(*) from cat_itens where vizinho_id = vid) >= 300 then raise exception 'limite de 300 itens'; end if;
    insert into cat_itens(vizinho_id, categoria, nome, descricao, preco, foto, disponivel, oculto, qtd, opcoes, ordem)
    values (vid, coalesce(nullif(trim(d->>'categoria'),''),'Produtos'), trim(d->>'nome'), nullif(trim(d->>'descricao'),''),
            (d->>'preco')::numeric, nullif(d->>'foto',''), coalesce((d->>'disponivel')::boolean,true),
            coalesce((d->>'oculto')::boolean,false), (d->>'qtd')::int, op,
            coalesce((d->>'ordem')::int, (select coalesce(max(ordem),0)+1 from cat_itens where vizinho_id = vid)))
    returning id into iid;
  else
    update cat_itens set categoria = coalesce(nullif(trim(d->>'categoria'),''),'Produtos'), nome = trim(d->>'nome'),
      descricao = nullif(trim(d->>'descricao'),''), preco = (d->>'preco')::numeric, foto = nullif(d->>'foto',''),
      disponivel = coalesce((d->>'disponivel')::boolean,true), oculto = coalesce((d->>'oculto')::boolean,false),
      qtd = (d->>'qtd')::int, opcoes = op
    where id = iid and vizinho_id = vid;
    if not found then return null; end if;
  end if;
  return iid;
end $$;

create or replace function public.cat_item_apagar(vid bigint, tk uuid, iid bigint) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not cat_ok(vid, tk) then return false; end if;
  delete from cat_itens where id = iid and vizinho_id = vid;
  return found;
end $$;

-- Disponível / Esgotado
create or replace function public.cat_disp(vid bigint, tk uuid, iid bigint, disp boolean) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not cat_ok(vid, tk) then return false; end if;
  update cat_itens set disponivel = disp where id = iid and vizinho_id = vid;
  return found;
end $$;

-- Baixa rápida: -1 / +1 na quantidade (devolve a quantidade nova)
create or replace function public.cat_qtd(vid bigint, tk uuid, iid bigint, delta int) returns int
language plpgsql security definer set search_path = public as $$
declare q int;
begin
  if not cat_ok(vid, tk) then return null; end if;
  if delta not between -1000 and 1000 then return null; end if;
  update cat_itens set qtd = greatest(0, coalesce(qtd,0) + delta) where id = iid and vizinho_id = vid returning qtd into q;
  return q;
end $$;

-- "Repor tudo": volta todos os itens pra Disponível
create or replace function public.cat_repor(vid bigint, tk uuid) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not cat_ok(vid, tk) then return false; end if;
  update cat_itens set disponivel = true where vizinho_id = vid;
  return true;
end $$;

-- 6) Função do ORGANIZADOR: ligar / desligar / ver o código / gerar código novo
--    acao: 'ligar' | 'desligar' | 'ver' | 'novo_codigo'
create or replace function public.admin_catalogo(senha text, vid bigint, acao text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r catalogos;
begin
  if not admin_ok(senha) then return null; end if;
  if not exists(select 1 from vizinhos where id = vid) then raise exception 'vizinho nao existe'; end if;
  if acao = 'ligar' then
    insert into catalogos(vizinho_id) values (vid) on conflict (vizinho_id) do update set ativo = true;
  elsif acao = 'desligar' then
    update catalogos set ativo = false where vizinho_id = vid;
  elsif acao = 'novo_codigo' then
    update catalogos set token = gen_random_uuid() where vizinho_id = vid;
  elsif acao <> 'ver' then
    raise exception 'acao invalida';
  end if;
  select * into r from catalogos where vizinho_id = vid;
  if not found then return jsonb_build_object('existe', false, 'ativo', false); end if;
  return jsonb_build_object('existe', true, 'ativo', r.ativo, 'token', r.token,
    'itens', (select count(*) from cat_itens where vizinho_id = vid));
end $$;

grant execute on function
  public.cat_painel(bigint, uuid), public.cat_cfg(bigint, uuid, jsonb), public.cat_item(bigint, uuid, jsonb),
  public.cat_item_apagar(bigint, uuid, bigint), public.cat_disp(bigint, uuid, bigint, boolean),
  public.cat_qtd(bigint, uuid, bigint, int), public.cat_repor(bigint, uuid),
  public.admin_catalogo(text, bigint, text)
to anon, authenticated;

select 'catalogo ok' as resultado;
