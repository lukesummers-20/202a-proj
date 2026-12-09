module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        IDLE     = 3'd0,
        ADDR     = 3'd1,
        ADDR_ACK = 3'd2,
        RX       = 3'd3,
        RX_ACK   = 3'd4,
        TX       = 3'd5
    } state_t;

    state_t st;

    logic [7:0] sh;      // shift register
    logic [3:0] cnt;     // bit counter
    logic [7:0] ptr;     // register pointer
    logic       first;   // next received byte is the pointer byte

    // ---------------- synchronizer and glitch filter ----------------
    logic scl_m, sda_m;
    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_m   <= 1'b1;
            sda_m   <= 1'b1;
            scl_f   <= 1'b1;
            sda_f   <= 1'b1;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_cnt <= 3'd0;
        end else begin
            scl_m <= scl;
            sda_m <= sda_i;
            scl_p <= scl_f;
            sda_p <= sda_f;
            // a level change is accepted only after 5 consecutive differing samples
            if (scl_m == scl_f) begin
                scl_cnt <= 3'd0;
            end else if (scl_cnt == 3'd4) begin
                scl_f   <= scl_m;
                scl_cnt <= 3'd0;
            end else begin
                scl_cnt <= scl_cnt + 3'd1;
            end
            if (sda_m == sda_f) begin
                sda_cnt <= 3'd0;
            end else if (sda_cnt == 3'd4) begin
                sda_f   <= sda_m;
                sda_cnt <= 3'd0;
            end else begin
                sda_cnt <= sda_cnt + 3'd1;
            end
        end
    end

    // ---------------- edge detection ----------------
    logic scl_rise, scl_fall, sda_fall, sda_rise, start_c, stop_c;

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        sda_fall = ~sda_f & sda_p;
        sda_rise = sda_f & ~sda_p;
        start_c  = sda_fall & scl_f;
        stop_c   = sda_rise & scl_f;
    end

    // ---------------- read data mux ----------------
    function automatic logic [7:0] readdata(input logic [7:0] p,
                                            input logic [7:0] r0,
                                            input logic [7:0] r1,
                                            input logic [7:0] r2,
                                            input logic [7:0] r3,
                                            input logic [7:0] r4,
                                            input logic [7:0] r5,
                                            input logic [7:0] r6,
                                            input logic [7:0] r7);
        case (p)
            8'd0:    readdata = r0;
            8'd1:    readdata = r1;
            8'd2:    readdata = r2;
            8'd3:    readdata = r3;
            8'd4:    readdata = r4;
            8'd5:    readdata = r5;
            8'd6:    readdata = r6;
            8'd7:    readdata = r7;
            default: readdata = 8'h00;
        endcase
    endfunction

    // ---------------- protocol state machine ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            st    <= IDLE;
            sh    <= 8'h00;
            cnt   <= 4'd0;
            ptr   <= 8'h00;
            first <= 1'b1;
            sda_o <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else if (start_c) begin
            st    <= ADDR;
            cnt   <= 4'd0;
            first <= 1'b1;
            sda_o <= 1'b1;
        end else if (stop_c) begin
            st    <= IDLE;
            sda_o <= 1'b1;
        end else begin
            // sampling on rising edge of scl
            if (scl_rise) begin
                case (st)
                    ADDR: begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd7) st <= ADDR_ACK;
                    end
                    ADDR_ACK: begin
                        cnt <= 4'd0;
                        if (sh[7:1] == 7'h3C) begin
                            if (sh[0]) begin
                                st <= TX;
                                sh <= readdata(ptr, reg0_o, reg1_o, reg2_o, reg3_o,
                                               reg4_i, reg5_i, reg6_i, reg7_i);
                            end else begin
                                st <= RX;
                            end
                        end else begin
                            st <= IDLE;
                        end
                    end
                    RX: begin
                        sh  <= {sh[6:0], sda_f};
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd7) st <= RX_ACK;
                    end
                    RX_ACK: begin
                        st  <= RX;
                        cnt <= 4'd0;
                        if (first) begin
                            ptr   <= sh;
                            first <= 1'b0;
                        end else begin
                            ptr <= ptr + 8'd1;
                            case (ptr)
                                8'd0: reg0_o <= sh;
                                8'd1: reg1_o <= sh;
                                8'd2: reg2_o <= sh;
                                8'd3: reg3_o <= sh;
                                default: ;
                            endcase
                        end
                    end
                    TX: begin
                        if (cnt == 4'd8) begin
                            // 9th pulse: master ACK (low) continues, NACK (high) ends
                            ptr <= ptr + 8'd1;
                            sh  <= readdata(ptr + 8'd1, reg0_o, reg1_o, reg2_o, reg3_o,
                                            reg4_i, reg5_i, reg6_i, reg7_i);
                            cnt <= 4'd0;
                            if (sda_f) st <= IDLE;
                        end
                    end
                    default: ;
                endcase
            end

            // driving sda_o on falling edge of scl
            if (scl_fall) begin
                case (st)
                    ADDR_ACK: sda_o <= (sh[7:1] == 7'h3C) ? 1'b0 : 1'b1;
                    TX: begin
                        if (cnt != 4'd8) begin
                            sda_o <= sh[7];
                            sh    <= {sh[6:0], 1'b0};
                            cnt   <= cnt + 4'd1;
                        end else begin
                            sda_o <= 1'b1;
                        end
                    end
                    RX_ACK: sda_o <= 1'b0;
                    default: sda_o <= 1'b1;
                endcase
            end
        end
    end

always @(posedge clk) begin if (start_c) $display("DBG %0t START",$time); if (stop_c) $display("DBG %0t STOP st=%0d",$time,st);
 if (scl_rise) $display("DBG %0t rise st=%0d cnt=%0d sh=%h ptr=%h sda_f=%b sda_o=%b",$time,st,cnt,sh,ptr,sda_f,sda_o);
 if (scl_fall) $display("DBG %0t fall st=%0d cnt=%0d sh=%h ptr=%h sda_f=%b sda_o=%b",$time,st,cnt,sh,ptr,sda_f,sda_o); end
endmodule
