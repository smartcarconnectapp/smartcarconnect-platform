import type {ButtonHTMLAttributes} from 'react';
import {clsx} from 'clsx';
import {twMerge} from 'tailwind-merge';
export function Button({className,...props}:ButtonHTMLAttributes<HTMLButtonElement>){return <button className={twMerge(clsx('inline-flex min-h-11 items-center justify-center gap-2 rounded-xl bg-[#153d39] px-4 py-2.5 text-sm font-semibold text-white focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-[#153d39] disabled:opacity-50',className))} {...props}/>;}
