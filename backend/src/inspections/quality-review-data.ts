import { SecondCylinderInput } from './cylinder-pair';
export type QualityReviewData = {
 secondCylinder?:SecondCylinderInput|null;
 usesTwoCylinders?:boolean; secondCylinderSerial?:string|null;
 certificateNumber: string; inspectionDate: string;
 owner: {fullName:string;phone?:string;iin?:string;kind?:string;bin?:string;address:string};
 vehicle: {vin:string;plateNumber:string;make:string;model:string;year?:number|null};
 cylinder: {shape?:string;serialNumber:string;manufacturer:string;volumeLiters:number;fuelType:string;reducerName:string;controlUnitName:string;producedAt?:string};
};

export type AdminInspectionData = QualityReviewData & { updatedAt: string; address: string; lat?: number | null; lng?: number | null; notes?: string; inspectorName?: string };
