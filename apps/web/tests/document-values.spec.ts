import {test,expect} from '@playwright/test';
import {suggestDocument,validDocumentValue} from '../src/document-values';

test('document suggestions preserve explicit amounts and dates with source lines',()=>{
 const result=suggestDocument('ยอดรวมสุทธิ ๑,๒๓๔.๕๐ บาท\nปริมาณ 25.500 ลิตร\nราคาต่อลิตร 40.20 บาท/ลิตร\nวันหมดอายุ 31/12/2569\nวันเริ่มมีผล 2026-01-01',94,['amount','quantity','unitPrice','expiresOn','effectiveFrom']);
 expect(result.values).toEqual({amount:'1234.50',quantity:'25.500',unitPrice:'40.20',expiresOn:'2026-12-31',effectiveFrom:'2026-01-01'});
 expect(result.source.amount).toBe('ยอดรวมสุทธิ ๑,๒๓๔.๕๐ บาท');
});
test('document suggestions reject ambiguity, low confidence, invalid dates and unlabelled amounts',()=>{
 expect(suggestDocument('subtotal 1000\nVAT 70\n1070',99,['amount']).values).toEqual({});
 expect(suggestDocument('grand total 1070\nยอดรวมสุทธิ 1100',99,['amount']).values).toEqual({});
 expect(suggestDocument('grand total 1070',69,['amount']).values).toEqual({});
 expect(suggestDocument('วันหมดอายุ 31/02/2569\nวันที่จ่ายจริง 11/12/69',99,['expiresOn','paidOn']).values).toEqual({});
 expect(suggestDocument('ยอดจ่ายจริง 100.001',99,['amount']).values).toEqual({});
 expect(validDocumentValue('expiresOn','2026-02-29')).toBe(false);
 expect(validDocumentValue('expiresOn','2028-02-29')).toBe(true);
 expect(validDocumentValue('amount','0')).toBe(false);
});
