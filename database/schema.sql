-- Guia Viver Coometal: banco de dados
create extension if not exists pgcrypto with schema extensions;

-- Anúncios do Desapega
create table if not exists public.ads (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  titulo text not null check (char_length(titulo) between 2 and 80),
  preco numeric(10,2) not null default 0 check (preco >= 0 and preco < 1000000),
  categoria text not null default 'casa',
  detalhes text check (char_length(detalhes) <= 600),
  rua text check (char_length(rua) <= 60),
  whatsapp text not null check (whatsapp ~ '^[0-9]{10,13}$'),
  foto text check (char_length(foto) <= 300),
  x int, y int,
  token uuid not null default gen_random_uuid(),
  ativo boolean not null default true
);
alter table public.ads enable row level security;

create or replace view public.anuncios as
  select id, created_at, titulo, preco, categoria, detalhes, rua, whatsapp, foto, x, y
  from public.ads
  where ativo and created_at > now() - interval '15 days'
  order by created_at desc;
grant select on public.anuncios to anon, authenticated;

-- Vizinhos do guia de serviços
create table if not exists public.vizinhos (
  id bigint generated always as identity primary key,
  nome text not null, cat text not null, descricao text not null,
  rua text, kw text, whatsapp text,
  dias int[] not null default '{1,2,3,4,5,6}', abre int not null default 9, fecha int not null default 18,
  verificado boolean not null default false, destaque boolean not null default false,
  x int, y int
);
alter table public.vizinhos enable row level security;
create policy "vizinhos leitura" on public.vizinhos for select to anon, authenticated using (true);

-- Avisos do condomínio
create table if not exists public.avisos (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  titulo text not null, texto text, autor text
);
alter table public.avisos enable row level security;
create policy "avisos leitura" on public.avisos for select to anon, authenticated using (true);

-- Telefones e links úteis
create table if not exists public.contatos (
  id bigint generated always as identity primary key,
  tipo text not null check (tipo in ('tel','whats','link')),
  titulo text not null, sub text, valor text not null, ordem int not null default 0
);
alter table public.contatos enable row level security;
create policy "contatos leitura" on public.contatos for select to anon, authenticated using (true);

-- Senha do organizador (guardada só como hash)
create table if not exists public.admin_cfg (id int primary key default 1 check (id = 1), hash text not null);
alter table public.admin_cfg enable row level security;

create or replace function public.admin_ok(senha text) returns boolean
language sql security definer set search_path = public, extensions as $$
  select exists(select 1 from admin_cfg where hash = crypt(senha, hash));
$$;

create or replace function public.admin_tem_senha() returns boolean
language sql security definer set search_path = public as $$ select exists(select 1 from admin_cfg); $$;

create or replace function public.admin_criar_senha(nova text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
begin
  if exists(select 1 from admin_cfg) then return false; end if;
  if char_length(nova) < 6 then raise exception 'senha curta'; end if;
  insert into admin_cfg(id, hash) values (1, crypt(nova, gen_salt('bf')));
  return true;
end $$;

-- Criar anúncio (devolve o código secreto pra pessoa poder marcar vendido)
create or replace function public.criar_anuncio(d jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r ads;
begin
  insert into ads(titulo, preco, categoria, detalhes, rua, whatsapp, foto, x, y)
  values (trim(d->>'titulo'), coalesce((d->>'preco')::numeric, 0), coalesce(d->>'categoria','casa'),
          nullif(trim(d->>'detalhes'),''), nullif(trim(d->>'rua'),''), regexp_replace(d->>'whatsapp','\D','','g'),
          nullif(d->>'foto',''), (d->>'x')::int, (d->>'y')::int)
  returning * into r;
  return jsonb_build_object('id', r.id, 'token', r.token);
end $$;

create or replace function public.anuncio_vendido(aid bigint, tk uuid) returns boolean
language sql security definer set search_path = public as $$
  with u as (update ads set ativo = false where id = aid and token = tk returning 1) select exists(select 1 from u);
$$;

create or replace function public.anuncio_renovar(aid bigint, tk uuid) returns boolean
language sql security definer set search_path = public as $$
  with u as (update ads set created_at = now() where id = aid and token = tk and ativo returning 1) select exists(select 1 from u);
$$;

-- Funções do organizador
create or replace function public.admin_salvar(senha text, tabela text, d jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare nid bigint := (d->>'id')::bigint;
begin
  if not admin_ok(senha) then raise exception 'senha errada'; end if;
  if tabela = 'vizinhos' then
    if nid is null then
      insert into vizinhos(nome,cat,descricao,rua,kw,whatsapp,dias,abre,fecha,verificado,destaque,x,y)
      values (d->>'nome',d->>'cat',d->>'descricao',d->>'rua',d->>'kw',d->>'whatsapp',
        array(select jsonb_array_elements_text(d->'dias')::int),(d->>'abre')::int,(d->>'fecha')::int,
        coalesce((d->>'verificado')::boolean,false),coalesce((d->>'destaque')::boolean,false),(d->>'x')::int,(d->>'y')::int)
      returning id into nid;
    else
      update vizinhos set nome=d->>'nome',cat=d->>'cat',descricao=d->>'descricao',rua=d->>'rua',kw=d->>'kw',whatsapp=d->>'whatsapp',
        dias=array(select jsonb_array_elements_text(d->'dias')::int),abre=(d->>'abre')::int,fecha=(d->>'fecha')::int,
        verificado=coalesce((d->>'verificado')::boolean,false),destaque=coalesce((d->>'destaque')::boolean,false),x=(d->>'x')::int,y=(d->>'y')::int
      where id = nid;
    end if;
  elsif tabela = 'avisos' then
    if nid is null then insert into avisos(titulo,texto,autor) values (d->>'titulo',d->>'texto',d->>'autor') returning id into nid;
    else update avisos set titulo=d->>'titulo',texto=d->>'texto',autor=d->>'autor' where id = nid; end if;
  elsif tabela = 'contatos' then
    if nid is null then insert into contatos(tipo,titulo,sub,valor,ordem) values (d->>'tipo',d->>'titulo',d->>'sub',d->>'valor',coalesce((d->>'ordem')::int,0)) returning id into nid;
    else update contatos set tipo=d->>'tipo',titulo=d->>'titulo',sub=d->>'sub',valor=d->>'valor',ordem=coalesce((d->>'ordem')::int,0) where id = nid; end if;
  else raise exception 'tabela invalida'; end if;
  return nid;
end $$;

create or replace function public.admin_apagar(senha text, tabela text, aid bigint) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not admin_ok(senha) then raise exception 'senha errada'; end if;
  if tabela = 'ads' then update ads set ativo = false where id = aid;
  elsif tabela = 'vizinhos' then delete from vizinhos where id = aid;
  elsif tabela = 'avisos' then delete from avisos where id = aid;
  elsif tabela = 'contatos' then delete from contatos where id = aid;
  else raise exception 'tabela invalida'; end if;
  return true;
end $$;

revoke all on function public.admin_ok(text) from anon, authenticated, public;
grant execute on function public.admin_tem_senha(), public.admin_criar_senha(text), public.criar_anuncio(jsonb),
  public.anuncio_vendido(bigint, uuid), public.anuncio_renovar(bigint, uuid),
  public.admin_salvar(text, text, jsonb), public.admin_apagar(text, text, bigint) to anon, authenticated;
create or replace function public.admin_entrar(senha text) returns boolean
language sql security definer set search_path = public as $$ select admin_ok(senha); $$;
grant execute on function public.admin_entrar(text) to anon, authenticated;

grant select on public.vizinhos, public.avisos, public.contatos to anon, authenticated;

-- Fotos dos anúncios (pública pra ver, só JPG até 1 MB)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fotos', 'fotos', true, 1048576, array['image/jpeg'])
on conflict (id) do nothing;
create policy "fotos envio" on storage.objects for insert to anon, authenticated with check (bucket_id = 'fotos');

-- Primeiro vizinho: o Gabriel
insert into public.vizinhos(nome,cat,descricao,rua,kw,whatsapp,dias,abre,fecha,verificado,destaque)
select 'Gabriel · internet e sites','tec','Wi-Fi que não pega, roteador, repetidor, câmera e computador. Também faço site, cardápio digital e artes pra quem vende.','Rua G, casa 306','internet wifi wi-fi roteador tecnico computador pc celular site arte cardapio camera','51996694625','{1,2,3,4,5,6}',18,22,true,true
where not exists (select 1 from public.vizinhos);

-- Telefones de emergência
insert into public.contatos(tipo,titulo,sub,valor,ordem)
select * from (values ('tel','Polícia','Emergência','190',90),('tel','SAMU','Emergência médica','192',91),('tel','Bombeiros','Emergência','193',92)) v
where not exists (select 1 from public.contatos);
