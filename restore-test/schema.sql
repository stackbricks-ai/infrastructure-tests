create table users(id serial primary key, email text unique not null, salt text not null, hash text not null);
create table customers(id serial primary key, name text not null, city text not null);
create table products(id serial primary key, name text not null, price numeric(10,2) not null);
create table orders(id bigserial primary key, customer_id int not null references customers, created_at timestamptz not null, status text not null, total numeric(12,2) not null default 0);
create table order_lines(id bigserial primary key, order_id bigint not null references orders, product_id int not null references products, quantity int not null, unit_price numeric(10,2) not null);
create table documents(id bigserial primary key, order_id bigint not null references orders, file_name text not null, created_at timestamptz not null);
