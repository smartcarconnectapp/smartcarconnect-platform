import type {ButtonHTMLAttributes} from 'react';
import {clsx} from 'clsx';
import {twMerge} from 'tailwind-merge';
type Variant='primary'|'secondary'|'destructive';
const variants:Record<Variant,string>={
 primary:'bg-primary text-primary-foreground hover:bg-accent',
 secondary:'bg-surface text-action-ink ring-1 ring-inset ring-control-border hover:bg-accent',
 destructive:'bg-danger-surface text-danger-ink ring-1 ring-inset ring-danger-ink hover:bg-danger-surface'
};
// Preserve the existing implicit form-submit behavior and caller overrides.
export function Button({className,variant='primary',...props}:ButtonHTMLAttributes<HTMLButtonElement>&{variant?:Variant}){return <button className={twMerge(clsx('inline-flex min-h-11 min-w-0 items-center justify-center gap-2 rounded-xl px-4 py-2.5 text-center text-sm font-semibold leading-normal focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-action-ink disabled:opacity-50',variants[variant],className))} {...props}/>;}
