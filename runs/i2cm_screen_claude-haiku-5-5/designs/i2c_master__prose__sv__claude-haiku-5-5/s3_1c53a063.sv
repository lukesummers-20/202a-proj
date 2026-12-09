module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  typedef enum logic [2:0] {
    PH_IDLE  = 3'd0,
    PH_START = 3'd1,
    PH_DATA  = 3'd2,
    PH_ACK   = 3'd3,
    PH_STOP  = 3'd4
  } phase_t;

  phase_t      ph;
  logic [1:0]  q;
  logic [2:0]  bitcnt;
  logic [15:0] cnt;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, shreg;
  logic        c_sto, c_rd, c_wr, c_ack;
  logic        tip, al, ifl, rxack, busy, held;
  logic        scl_id, sda_id;
  logic        acc, cmd_go;
  logic        scl_d, sda_d, bitval;
  logic        adv, samp, start_det, stop_det, lost, finish;
  logic [7:0]  rdval;

  always_comb begin
    acc        = cyc_i && stb_i && !ack_o;
    cmd_go     = acc && we_i && (adr_i == 3'd4) && en &&
                 (dat_i[6] || dat_i[5] || dat_i[4]);
    start_det  = scl_i && scl_id && sda_id && !sda_i;
    stop_det   = scl_i && scl_id && !sda_id && sda_i;
    bitval     = c_wr ? shreg[7] : 1'b1;
    adv        = (ph != PH_IDLE) && (!scl_d || scl_i) && (cnt == prer);
    samp       = adv && (q == 2'd2);
    finish     = adv && (q == 2'd3) &&
                 ((ph == PH_STOP) || (ph == PH_ACK && !c_sto));
    lost       = (ph != PH_IDLE) &&
                 ((stop_det && ph != PH_STOP) ||
                  (samp && ph == PH_DATA && c_wr && bitval && !sda_i) ||
                  (samp && ph == PH_ACK && c_rd && c_ack && !sda_i));
  end

  // Bus line waveform for the current quarter
  always_comb begin
    scl_d = 1'b1;
    sda_d = sda_o;
    case (ph)
      PH_IDLE: begin
        scl_d = ~held;
        sda_d = sda_o;
      end
      PH_START: begin
        case (q)
          2'd0:    begin scl_d = ~held; sda_d = 1'b1; end
          2'd1:    begin scl_d = 1'b1;  sda_d = 1'b1; end
          2'd2:    begin scl_d = 1'b1;  sda_d = 1'b0; end
          default: begin scl_d = 1'b0;  sda_d = 1'b0; end
        endcase
      end
      PH_DATA: begin
        scl_d = (q == 2'd1) || (q == 2'd2);
        sda_d = bitval;
      end
      PH_ACK: begin
        scl_d = (q == 2'd1) || (q == 2'd2);
        sda_d = c_wr ? 1'b1 : c_ack;
      end
      PH_STOP: begin
        case (q)
          2'd0:    begin scl_d = 1'b0; sda_d = 1'b0; end
          2'd1:    begin scl_d = 1'b1; sda_d = 1'b0; end
          2'd2:    begin scl_d = 1'b1; sda_d = 1'b0; end
          default: begin scl_d = 1'b1; sda_d = 1'b1; end
        endcase
      end
      default: begin
        scl_d = 1'b1;
        sda_d = sda_o;
      end
    endcase
  end

  // Register read mux
  always_comb begin
    case (adr_i)
      3'd0:    rdval = prer[7:0];
      3'd1:    rdval = prer[15:8];
      3'd2:    rdval = {en, ien, 6'b0};
      3'd3:    rdval = rxr;
      3'd4:    rdval = {rxack, busy, al, 3'b000, tip, ifl};
      default: rdval = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer    <= 16'hFFFF;
      en      <= 1'b0;
      ien     <= 1'b0;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      shreg   <= 8'h00;
      c_sto   <= 1'b0;
      c_rd    <= 1'b0;
      c_wr    <= 1'b0;
      c_ack   <= 1'b0;
      tip     <= 1'b0;
      al      <= 1'b0;
      ifl     <= 1'b0;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      held    <= 1'b0;
      scl_id  <= 1'b1;
      sda_id  <= 1'b1;
      scl_o   <= 1'b1;
      sda_o   <= 1'b1;
      ph      <= PH_IDLE;
      q       <= 2'd0;
      bitcnt  <= 3'd0;
      cnt     <= 16'd0;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
      inta_o  <= 1'b0;
    end else begin
      scl_id <= scl_i;
      sda_id <= sda_i;
      ack_o  <= acc;
      inta_o <= ifl && ien;
      if (acc) dat_o <= rdval;

      // Register writes
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin
            en  <= dat_i[7];
            ien <= dat_i[6];
          end
          3'd3: txr <= dat_i;
          3'd4: if (dat_i[0]) ifl <= 1'b0;
          default: ;
        endcase
      end

      // Command start
      if (cmd_go) begin
        tip    <= 1'b1;
        c_sto  <= dat_i[6];
        c_rd   <= dat_i[5];
        c_wr   <= dat_i[4];
        c_ack  <= dat_i[3];
        shreg  <= txr;
        if (dat_i[7]) al <= 1'b0;
        ph     <= dat_i[7] ? PH_START :
                  ((dat_i[5] || dat_i[4]) ? PH_DATA : PH_STOP);
        q      <= 2'd0;
        cnt    <= 16'd0;
        bitcnt <= 3'd0;
      end else if (ph != PH_IDLE) begin
        if (!scl_d || scl_i) begin
          if (cnt == prer) begin
            cnt <= 16'd0;
            q   <= q + 2'd1;
            if (q == 2'd2) begin
              if (ph == PH_DATA && !c_wr) shreg <= {shreg[6:0], sda_i};
              if (ph == PH_ACK && c_wr)   rxack <= sda_i;
            end
            if (q == 2'd3) begin
              case (ph)
                PH_START: begin
                  ph     <= PH_DATA;
                  bitcnt <= 3'd0;
                end
                PH_DATA: begin
                  if (c_wr) shreg <= {shreg[6:0], 1'b0};
                  if (bitcnt == 3'd7) ph <= PH_ACK;
                  else bitcnt <= bitcnt + 3'd1;
                end
                PH_ACK: begin
                  if (c_sto) ph <= PH_STOP;
                  else       ph <= PH_IDLE;
                end
                PH_STOP: ph <= PH_IDLE;
                default: ;
              endcase
            end
          end else begin
            cnt <= cnt + 16'd1;
          end
        end
      end

      scl_o <= scl_d;
      sda_o <= sda_d;

      // BUSY tracks the bus
      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // Command completion
      if (finish) begin
        tip  <= 1'b0;
        ifl  <= 1'b1;
        ph   <= PH_IDLE;
        held <= !c_sto;
        if (c_rd) rxr <= shreg;
      end

      // Arbitration loss (highest priority)
      if (lost) begin
        al    <= 1'b1;
        ifl   <= 1'b1;
        tip   <= 1'b0;
        ph    <= PH_IDLE;
        held  <= 1'b0;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
      end
    end
  end

endmodule
